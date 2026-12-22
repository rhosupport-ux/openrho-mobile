// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Listen: the reply read-aloud state machine, its disk cache key, and the
/// markdown-to-speech cleaning. Listen never touches the coding session — the
/// controller's whole dependency surface is speech, cache and playback, all
/// faked here, so no `OpenCodeClient` can be reached from a Listen tap.
@MainActor
@Suite(.serialized)
struct ListenControllerTests {
  private final class SpeechProbe: @unchecked Sendable {
    let calls = LockIsolated<[String]>([])
    let stops = LockIsolated<[UUID]>([])
    let holdSynthesis = LockIsolated(false)
    let holdFirstStop = LockIsolated(false)
    private let gate = LockIsolated<[CheckedContinuation<Void, Never>]>([])
    private let stopGate = LockIsolated<[CheckedContinuation<Void, Never>]>([])
    var result: Result<SpeechAudio, any Error> = .success(SpeechAudio(samples: [0, 0.25, -0.25], sampleRate: 22_050))

    var client: SpeechClient {
      let stop: @Sendable (UUID) async -> Void = { [self] id in
        let count = stops.withValue { ids -> Int in
          ids.append(id)
          return ids.count
        }
        if count == 1, holdFirstStop.value {
          await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            stopGate.withValue { $0.append(continuation) }
          }
        }
      }
      return SpeechClient(
        synthesize: { [self] id, text in
          calls.withValue { $0.append(text) }
          return try await withTaskCancellationHandler {
            if holdSynthesis.value {
              await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gate.withValue { $0.append(continuation) }
              }
            }
            return try await result.get()
          } onCancel: {
            Task { await stop(id) }
          }
        },
        stop: stop
      )
    }

    func releaseSynthesis() {
      let pending = gate.withValue { gate -> [CheckedContinuation<Void, Never>] in
        defer { gate = [] }
        return gate
      }
      pending.forEach { $0.resume() }
    }

    func releaseStop() {
      let pending = stopGate.withValue { gate -> [CheckedContinuation<Void, Never>] in
        defer { gate = [] }
        return gate
      }
      pending.forEach { $0.resume() }
    }
  }

  private final class BackendProbe: @unchecked Sendable {
    let played = LockIsolated<[Int]>([])
    let pauses = LockIsolated(0)
    let resumes = LockIsolated(0)
    let stops = LockIsolated(0)
    let holdPlayback = LockIsolated(false)
    private let gate = LockIsolated<[CheckedContinuation<Void, Never>]>([])

    var backend: ListenPlaybackBackend {
      ListenPlaybackBackend(
        play: { [self] _, data in
          played.withValue { $0.append(data.count) }
          if holdPlayback.value {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
              gate.withValue { $0.append(continuation) }
            }
          }
        },
        pause: { [self] in pauses.withValue { $0 += 1 } },
        resume: { [self] in resumes.withValue { $0 += 1 } },
        stop: { [self] _ in
          stops.withValue { $0 += 1 }
          releasePlayback()
        }
      )
    }

    func releasePlayback() {
      let pending = gate.withValue { gate -> [CheckedContinuation<Void, Never>] in
        defer { gate = [] }
        return gate
      }
      pending.forEach { $0.resume() }
    }
  }

  private func tempCache() -> ListenCache {
    ListenCache(directory: FileManager.default.temporaryDirectory
      .appending(component: "listen-tests-\(UUID().uuidString)", directoryHint: .isDirectory))
  }

  private func waitUntil(_ condition: @MainActor () -> Bool) async {
    for _ in 0 ..< 400 where !condition() {
      try? await Task.sleep(for: .milliseconds(5))
    }
    #expect(condition(), "timed out waiting for Listen state")
  }

  // MARK: Spoken text

  @Test func spokenTextStripsMarkdownAndCollapsesCode() {
    let markdown = """
    ## Result

    The fix is in **VoiceRoute.swift**, see [the doc](https://example.com/voice).

    ```swift
    let neverRead = 1
    ```

    Ship `it` now.
    """
    let spoken = ListenText.spoken(from: markdown)
    #expect(!spoken.contains("#"))
    #expect(!spoken.contains("**"))
    #expect(!spoken.contains("`"))
    #expect(!spoken.contains("https://example.com"))
    #expect(!spoken.contains("neverRead"))
    #expect(spoken.contains("The fix is in VoiceRoute.swift"))
    #expect(spoken.contains("the doc"))
    #expect(spoken.contains("Ship it now."))
  }

  // MARK: Cache key and WAV

  @Test func cacheKeyChangesWithMessageTextVoiceAndRate() {
    let base = ListenCache.key(messageID: "m1", text: "hello", voice: "system", rate: 0.5)
    #expect(base.count == 64)
    #expect(base == ListenCache.key(messageID: "m1", text: "hello", voice: "system", rate: 0.5))
    #expect(base != ListenCache.key(messageID: "m2", text: "hello", voice: "system", rate: 0.5))
    #expect(base != ListenCache.key(messageID: "m1", text: "hello!", voice: "system", rate: 0.5))
    #expect(base != ListenCache.key(messageID: "m1", text: "hello", voice: "rhea", rate: 0.5))
    #expect(base != ListenCache.key(messageID: "m1", text: "hello", voice: "system", rate: 0.45))
  }

  @Test func speechAudioWritesACanonicalWAV() {
    let wav = SpeechAudio(samples: [0, 0.5, -0.5], sampleRate: 22_050).wavData()
    #expect(wav.count == 44 + 6)
    #expect(String(decoding: wav[0 ..< 4], as: UTF8.self) == "RIFF")
    #expect(String(decoding: wav[8 ..< 12], as: UTF8.self) == "WAVE")
    #expect(String(decoding: wav[12 ..< 16], as: UTF8.self) == "fmt ")
    #expect([UInt8](wav[24 ..< 28]) == [0x22, 0x56, 0, 0], "22_050 Hz little-endian")
    #expect(String(decoding: wav[36 ..< 40], as: UTF8.self) == "data")
  }

  @Test func cacheRoundTripsAClip() {
    let cache = tempCache()
    let key = ListenCache.key(messageID: "m1", text: "cache me", voice: "system", rate: 0.5)
    #expect(cache.load(key: key) == nil)
    let wav = SpeechAudio(samples: [0, 0.5, -0.5], sampleRate: 22_050).wavData()
    cache.save(wav, key: key)
    #expect(cache.load(key: key) == wav)
    cache.save(Data(), key: key)
    #expect(cache.load(key: key) == wav, "an empty clip never overwrites a real one")
  }

  // MARK: State machine

  @Test func toggleSynthesizesPlaysThenReturnsToIdle() async {
    let speech = SpeechProbe()
    let backend = BackendProbe()
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: backend.backend)
    #expect(controller.phase(for: "m1") == nil)

    controller.toggle(entryID: "m1", text: "Hello there.")
    await waitUntil { backend.played.value.count == 1 && controller.phase(for: "m1") == nil }
    #expect(speech.calls.value == ["Hello there."])
    #expect(backend.played.value.first == 44 + 6)
  }

  @Test func secondTapPausesAndThirdResumes() async {
    let speech = SpeechProbe()
    let backend = BackendProbe()
    backend.holdPlayback.withValue { $0 = true }
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: backend.backend)

    controller.toggle(entryID: "m1", text: "Hello there.")
    await waitUntil { controller.phase(for: "m1") == .playing }
    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(controller.phase(for: "m1") == .paused)
    #expect(backend.pauses.value == 1)
    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(controller.phase(for: "m1") == .playing)
    #expect(backend.resumes.value == 1)

    controller.stop()
    await waitUntil { controller.phase(for: "m1") == nil }
    #expect(backend.stops.value > 0)
  }

  @Test func tappingWhileLoadingStopsTheClip() async {
    let speech = SpeechProbe()
    speech.holdSynthesis.withValue { $0 = true }
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: BackendProbe().backend)

    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(controller.phase(for: "m1") == .loading)
    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(controller.phase(for: "m1") == nil)

    speech.releaseSynthesis()
    await waitUntil { speech.calls.value.count == 1 }
    try? await Task.sleep(for: .milliseconds(20))
    #expect(controller.phase(for: "m1") == nil, "a stale synthesis never revives a stopped clip")
  }

  @Test func delayedStopForTheFirstReplyCannotCancelTheSecond() async {
    let speech = SpeechProbe()
    speech.holdSynthesis.withValue { $0 = true }
    speech.holdFirstStop.withValue { $0 = true }
    let backend = BackendProbe()
    backend.holdPlayback.withValue { $0 = true }
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: backend.backend)

    controller.toggle(entryID: "m1", text: "First.")
    await waitUntil { speech.calls.value == ["First."] }
    speech.holdSynthesis.withValue { $0 = false }
    controller.toggle(entryID: "m2", text: "Second.")
    await waitUntil { speech.stops.value.count == 1 && controller.phase(for: "m2") == .playing }
    #expect(backend.played.value.count == 1, "B starts while A's stop is still delayed")

    speech.releaseStop()
    try? await Task.sleep(for: .milliseconds(20))
    #expect(controller.phase(for: "m2") == .playing)
    #expect(speech.stops.value.count == 1, "Only A's UUID was stopped")
    controller.stop()
    speech.releaseSynthesis()
    backend.releasePlayback()
  }

  @Test func emptySpeechAndCurrentCancellationReturnToIdle() async {
    let speech = SpeechProbe()
    speech.result = .failure(CancellationError())
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: BackendProbe().backend)

    controller.toggle(entryID: "m1", text: "   ")
    await waitUntil { controller.phase(for: "m1") == nil }
  }

  @Test func aFailedSynthesisMarksFailedAndTheNextTapRetries() async {
    let speech = SpeechProbe()
    speech.result = .failure(ListenError.synthesis)
    let backend = BackendProbe()
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: backend.backend)

    controller.toggle(entryID: "m1", text: "Hello there.")
    await waitUntil { controller.phase(for: "m1") == .failed }

    speech.result = .success(SpeechAudio(samples: [0], sampleRate: 22_050))
    controller.toggle(entryID: "m1", text: "Hello there.")
    await waitUntil { backend.played.value.count == 1 && controller.phase(for: "m1") == nil }
    #expect(speech.calls.value.count == 2)
  }

  @Test func anotherReplyReplacesTheOnePlaying() async {
    let speech = SpeechProbe()
    let backend = BackendProbe()
    backend.holdPlayback.withValue { $0 = true }
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: backend.backend)

    controller.toggle(entryID: "m1", text: "First.")
    await waitUntil { controller.phase(for: "m1") == .playing }
    controller.toggle(entryID: "m2", text: "Second.")
    #expect(controller.phase(for: "m1") == nil)
    await waitUntil { controller.phase(for: "m2") == .playing }
    controller.stop()
    await waitUntil { controller.phase(for: "m2") == nil }
  }

  // MARK: Cache reuse

  @Test func replayingAnUnchangedReplyHitsTheCache() async {
    let speech = SpeechProbe()
    let backend = BackendProbe()
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: backend.backend)

    controller.toggle(entryID: "m1", text: "Cache me.")
    await waitUntil { backend.played.value.count == 1 && controller.phase(for: "m1") == nil }
    controller.toggle(entryID: "m1", text: "Cache me.")
    await waitUntil { backend.played.value.count == 2 && controller.phase(for: "m1") == nil }
    #expect(speech.calls.value.count == 1, "the second play came from the disk cache")
  }

  @Test func anEditedReplySynthesizesAgain() async {
    let speech = SpeechProbe()
    let backend = BackendProbe()
    let controller = ListenController(speech: speech.client, cache: tempCache(), backend: backend.backend)

    controller.toggle(entryID: "m1", text: "Cache me.")
    await waitUntil { backend.played.value.count == 1 && controller.phase(for: "m1") == nil }
    controller.toggle(entryID: "m1", text: "Cache me, edited.")
    await waitUntil { backend.played.value.count == 2 && controller.phase(for: "m1") == nil }
    #expect(speech.calls.value.count == 2, "a changed text is a different clip")
  }
}
