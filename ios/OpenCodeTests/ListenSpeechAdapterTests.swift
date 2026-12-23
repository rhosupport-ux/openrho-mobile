// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// The real iOS voice, on a reply as long as the one that stayed silent.
@MainActor
@Suite(.serialized)
struct ListenSpeechAdapterTests {
  nonisolated static let longReply = ListenText.spoken(from: """
  # Coach: tough, not cruel

  **Read these first:** https://example.com/what-is-ownership/ and [the plan](https://example.org/plan).
  The file is `C:\\Users\\me\\Documents\\coach.md`.

  | Day | Load |
  |---|---|
  | One | Light |

  """ + String(repeating: "- **Own the miss.** Then do the next session, on time. No excuses, no spiral, see https://example.com/a.\n", count: 60))

  @Test func theFirstSentenceSoundsAtOnceThroughThePlaybackSession() async throws {
    let sessions = LockIsolated<[Bool]>([])
    let released = LockIsolated(0)
    let reading = withDependencies {
      $0.audioSessionOwner = AudioSessionOwner()
      $0.mediaPlaybackAudio = MediaPlaybackAudio(
        activate: { shared in
          sessions.withValue { $0.append(shared) }
          try MediaPlaybackAudio.live.activate(shared)
        },
        deactivate: { released.withValue { $0 += 1 } }
      )
    } operation: {
      SpeechClient.liveValue.read(ListenText.pieces(of: Self.longReply), "")
    }
    #expect(sessions.value == [false], "Listen asks for the sound itself, so the ring switch can’t mute it")
    let began = ContinuousClock.now
    var first: SpeechClient.Event?
    for try await event in reading.events {
      first = event
      break
    }
    #expect(first == .sounding)
    #expect(ContinuousClock.now - began < ListenController.patience)
    // Leaving the loop drops the stream only with its last reference.
    withExtendedLifetime(reading) {}
  }

  @Test func aCallThatTakesTheSoundEndsTheReading() async throws {
    let owner = AudioSessionOwner()
    let reading = withDependencies {
      $0.audioSessionOwner = owner
      $0.mediaPlaybackAudio = MediaPlaybackAudio(activate: { _ in }, deactivate: {})
    } operation: {
      SpeechClient.liveValue.read(["Hello there."], "")
    }
    let call = owner.holder(deactivate: {})
    try call.activate {}
    await #expect(throws: CancellationError.self) {
      for try await _ in reading.events {}
    }
    call.release()
  }

  @Test func aRefusedSessionIsAReason() async {
    let reading = withDependencies {
      $0.audioSessionOwner = AudioSessionOwner()
      $0.mediaPlaybackAudio = MediaPlaybackAudio(activate: { _ in throw URLError(.unknown) }, deactivate: {})
    } operation: {
      SpeechClient.liveValue.read(["Hello there."], "")
    }
    await #expect(throws: ListenError.audioBusy) {
      for try await _ in reading.events {}
    }
  }
}
