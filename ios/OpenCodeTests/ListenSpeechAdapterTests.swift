// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
import AVFoundation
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
      SpeechClient.liveValue.read(ListenText.pieces(of: Self.longReply), "", 1)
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

  /// Dictation or a talk pauses the reading at its word. It never starts again
  /// by itself, and a tap reads on from there.
  @Test func aCallThatTakesTheSoundPausesTheReadingAndKeepsThePlace() async throws {
    let owner = AudioSessionOwner()
    let asked = LockIsolated(0)
    let reading = withDependencies {
      $0.audioSessionOwner = owner
      $0.mediaPlaybackAudio = MediaPlaybackAudio(activate: { _ in asked.withValue { $0 += 1 } }, deactivate: {})
    } operation: {
      SpeechClient.liveValue.read(ListenText.pieces(of: Self.longReply), "", 1)
    }
    var events = reading.events.makeAsyncIterator()
    var place = 0.0
    while place == 0, let event = try await events.next() {
      if case let .reached(part) = event { place = part }
    }
    let ended = LockIsolated(false)
    let call = owner.holder(deactivate: { ended.setValue(true) })
    try call.activate {}
    while let event = try await events.next(), event != .paused {
      if case let .reached(part) = event { place = part }
    }
    call.release()
    #expect(ended.value, "The paused reading doesn’t keep the call’s audio session")
    try await Task.sleep(for: .milliseconds(200))
    #expect(asked.value == 1, "It doesn’t start again by itself")

    reading.resume()
    while let event = try await events.next(), event != .sounding {
      if case let .reached(part) = event { #expect(part >= place) }
    }
    #expect(asked.value == 2)
  }

  /// A phone call switches the session off, so going on asks for it again.
  @Test func resumingAsksForTheSoundAgain() async throws {
    let asked = LockIsolated(0)
    let reading = withDependencies {
      $0.audioSessionOwner = AudioSessionOwner()
      $0.mediaPlaybackAudio = MediaPlaybackAudio(activate: { _ in asked.withValue { $0 += 1 } }, deactivate: {})
    } operation: {
      SpeechClient.liveValue.read(["Hello there."], "", 1)
    }
    reading.pause()
    reading.resume()
    #expect(asked.value == 2)
  }

  /// The phone rings: Listen pauses, and goes on when iOS gives the sound back.
  @Test func aPhoneCallPausesAndTheReadingGoesOnAfterIt() async throws {
    let asked = LockIsolated(0)
    let reading = withDependencies {
      $0.audioSessionOwner = AudioSessionOwner()
      $0.mediaPlaybackAudio = MediaPlaybackAudio(activate: { _ in asked.withValue { $0 += 1 } }, deactivate: {})
    } operation: {
      SpeechClient.liveValue.read(ListenText.pieces(of: Self.longReply), "", 1)
    }
    func phone(_ type: AVAudioSession.InterruptionType, _ options: AVAudioSession.InterruptionOptions = []) {
      NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [
        AVAudioSessionInterruptionTypeKey: type.rawValue, AVAudioSessionInterruptionOptionKey: options.rawValue,
      ])
    }
    var events = reading.events.makeAsyncIterator()
    #expect(try await events.next() == .sounding)
    phone(.began)
    while try await events.next() != .paused {}
    #expect(asked.value == 1)
    phone(.ended, .shouldResume)
    while try await events.next() != .sounding {}
    #expect(asked.value == 2)

    reading.pause()
    phone(.began)
    phone(.ended, .shouldResume)
    try await Task.sleep(for: .milliseconds(100))
    #expect(asked.value == 2, "one the person paused stays paused")
  }

  /// The real voice goes on after a jump and a new speed, and a jump past the end ends it.
  @Test func theRealVoiceJumpsAndGoesOn() async throws {
    let reading = withDependencies {
      $0.audioSessionOwner = AudioSessionOwner()
      $0.mediaPlaybackAudio = MediaPlaybackAudio(activate: { _ in }, deactivate: {})
    } operation: {
      SpeechClient.liveValue.read(ListenText.pieces(of: Self.longReply), "", 1)
    }
    var events = reading.events.makeAsyncIterator()
    #expect(try await events.next() == .sounding)
    reading.move(60)
    while try await events.next() != .sounding {}
    var part = 0.0
    while part == 0, case let .reached(now) = try await events.next() { part = now }
    #expect(part > 0.05)
    reading.setSpeed(2)
    while try await events.next() != .sounding {}
    reading.move(3600)
    while let event = try await events.next() {
      if case .reached(1) = event { part = 1 }
    }
    #expect(part == 1)
  }

  /// Renders one sentence at each speed: twice as fast takes about half as long.
  @Test func theSpeedsAreWhatTheySay() async throws {
    let text = "The fix is in the login form, and the tests for it are green. Next, I will look at the page that comes after it."
    func length(_ speed: Double) async -> Double {
      let synthesizer = AVSpeechSynthesizer()
      let utterance = AVSpeechUtterance(string: text)
      utterance.rate = SpeechClient.rate(at: speed)
      let seconds = LockIsolated(0.0)
      await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        let isDone = LockIsolated(false)
        synthesizer.write(utterance) { buffer in
          if let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 {
            seconds.withValue { $0 += Double(buffer.frameLength) / buffer.format.sampleRate }
          } else if isDone.withValue({ was in defer { was = true }; return !was }) {
            done.resume()
          }
        }
      }
      withExtendedLifetime(synthesizer) {}
      return seconds.value
    }
    let normal = await length(1)
    for speed in ListenPlace.speeds.dropFirst() {
      let factor = normal / (await length(speed))
      print("LISTEN SPEED \(speed): \(factor)")
      #expect(abs(factor / speed - 1) < 0.15, "\(speed)× reads \(factor)× as fast")
    }
  }

  @Test func aRefusedSessionIsAReason() async {
    let reading = withDependencies {
      $0.audioSessionOwner = AudioSessionOwner()
      $0.mediaPlaybackAudio = MediaPlaybackAudio(activate: { _ in throw URLError(.unknown) }, deactivate: {})
    } operation: {
      SpeechClient.liveValue.read(["Hello there."], "", 1)
    }
    await #expect(throws: ListenError.audioBusy) {
      for try await _ in reading.events {}
    }
  }
}
