// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Listen: the read-aloud state machine and what becomes of the words. Listen
/// never touches the coding session: its whole dependency surface is speech, faked
/// here, so no `OpenCodeClient` can be reached from a Listen tap.
@MainActor
@Suite(.serialized)
struct ListenControllerTests {
  /// A voice that says what the test tells it to.
  @MainActor
  private final class Voice {
    struct Read {
      var pieces: [String]
      var voice: String
      var events: AsyncThrowingStream<SpeechClient.Event, any Error>.Continuation
    }

    var reads: [Read] = []
    var pauses = 0
    var resumes = 0
    var ended = 0
    var isSilenced = false

    var client: SpeechClient {
      SpeechClient(
        read: { pieces, voice in
          let (events, continuation) = AsyncThrowingStream<SpeechClient.Event, any Error>.makeStream()
          continuation.onTermination = { _ in Task { @MainActor in self.ended += 1 } }
          self.reads.append(Read(pieces: pieces, voice: voice, events: continuation))
          return SpeechClient.Reading(
            events: events,
            pause: { self.pauses += 1 },
            resume: {
              self.resumes += 1
              continuation.yield(.sounding)
            }
          )
        },
        another: { $0.isEmpty ? "spare" : "" },
        isSilenced: { self.isSilenced }
      )
    }

    func sound() { reads.last?.events.yield(.sounding) }
    func finish() { reads.last?.events.finish() }
  }

  private func waitUntil(_ condition: @MainActor () -> Bool, _ line: SourceLocation = #_sourceLocation) async {
    for _ in 0 ..< 400 where !condition() {
      try? await Task.sleep(for: .milliseconds(5))
    }
    #expect(condition(), "timed out waiting for Listen state", sourceLocation: line)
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

  @Test(arguments: [
    ("https://example.com/", "example.com"),
    ("See https://www.example.com/what-is-this/?a=1. Then stop.", "See example.com. Then stop."),
    ("(https://a.example/b), ok", "(a.example), ok"),
    (#"Open C:\Users\me\My Files\coach.md now."#, "Open coach.md now."),
    ("in /home/me/work/coach.md.", "in coach.md."),
    ("edit src/app/main.kt on 12/22/2026", "edit main.kt on 12/22/2026"),
    ("and/or 24/7", "and/or 24/7"),
    ("| Day | Load |\n|---|:--:|\n| One | Light |", "Day, Load\nOne, Light"),
  ])
  func addressesPathsAndTablesReadLikeWords(written: String, spoken: String) {
    #expect(ListenText.readable(written) == spoken)
  }

  @Test func aLongReplyIsReadSentenceBySentence() {
    let pieces = ListenText.pieces(of: "How he talks\n\nShort. One thing at a time.\n—\n1. Reset now.")
    #expect(pieces.first == "How he talks")
    #expect(pieces.contains("Short."))
    #expect(pieces.contains("One thing at a time."))
    #expect(!pieces.contains("—"))
  }

  // MARK: State machine

  @Test func aTapReadsAndReturnsToIdle() async {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    #expect(controller.phase(for: "m1") == nil)

    controller.toggle(entryID: "m1", text: "Hello there. How are you?")
    #expect(controller.phase(for: "m1") == .loading)
    #expect(voice.reads.map(\.pieces) == [["Hello there.", "How are you?"]])
    voice.sound()
    await waitUntil { controller.phase(for: "m1") == .playing }
    #expect(controller.note(for: "m1") == nil)
    voice.finish()
    await waitUntil { controller.phase(for: "m1") == nil }
  }

  @Test func secondTapPausesAndThirdResumes() async {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    controller.toggle(entryID: "m1", text: "Hello there.")
    voice.sound()
    await waitUntil { controller.phase(for: "m1") == .playing }
    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(controller.phase(for: "m1") == .paused)
    #expect(voice.pauses == 1)
    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(controller.phase(for: "m1") == .playing)
    #expect(voice.resumes == 1)

    controller.stop()
    #expect(controller.phase(for: "m1") == nil)
    await waitUntil { voice.ended == 1 }
  }

  @Test func iOSPausingItShowsPlay() async {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    controller.toggle(entryID: "m1", text: "Hello there.")
    voice.sound()
    voice.reads[0].events.yield(.paused)
    await waitUntil { controller.phase(for: "m1") == .paused }
  }

  @Test func tappingWhileLoadingStopsIt() async {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    controller.toggle(entryID: "m1", text: "Hello there.")
    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(controller.phase(for: "m1") == nil)
    voice.sound()
    await waitUntil { voice.ended == 1 }
    #expect(controller.phase(for: "m1") == nil, "a late sound never revives a stopped reading")
  }

  @Test func nothingToSayNeverStarts() {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    controller.toggle(entryID: "m1", text: "  \n—")
    #expect(controller.phase(for: "m1") == nil)
    #expect(voice.reads.isEmpty)
  }

  @Test func anotherReplyReplacesTheOnePlaying() async {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    controller.toggle(entryID: "m1", text: "First.")
    voice.sound()
    await waitUntil { controller.phase(for: "m1") == .playing }
    controller.toggle(entryID: "m2", text: "Second.")
    #expect(controller.phase(for: "m1") == nil)
    voice.sound()
    await waitUntil { controller.phase(for: "m2") == .playing }
    voice.reads[0].events.finish()
    await waitUntil { voice.ended == 1 }
    #expect(controller.phase(for: "m2") == .playing, "the first reply's end never stops the second")
  }

  @Test func aTakenOverSessionEndsQuietlyAndABusyOneSaysSo() async {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    controller.toggle(entryID: "m1", text: "Hello there.")
    voice.sound()
    voice.reads[0].events.finish(throwing: CancellationError())
    await waitUntil { controller.phase(for: "m1") == nil }

    controller.toggle(entryID: "m1", text: "Hello there.")
    voice.reads[1].events.finish(throwing: ListenError.audioBusy)
    await waitUntil { controller.phase(for: "m1") == .failed }
    #expect(controller.note(for: "m1") == "A call has the sound. Tap ! to retry.")
  }

  // MARK: Never silence without a word

  /// A voice that never answers: words after a moment, the reason after ten
  /// seconds, and the next tap reads with another voice.
  @Test func aVoiceThatNeverAnswersIsReplaced() async {
    let voice = Voice()
    let clock = TestClock()
    let controller = ListenController(speech: voice.client, clock: clock)
    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(controller.note(for: "m1") == nil)
    await clock.advance(by: .milliseconds(1500))
    #expect(controller.note(for: "m1") == "Getting the voice ready…")
    #expect(controller.phase(for: "m1") == .loading)
    await clock.advance(by: .milliseconds(8500))
    #expect(controller.phase(for: "m1") == .failed)
    #expect(controller.note(for: "m1") == "No sound. Tap ! for another voice.")
    await waitUntil { voice.ended == 1 }

    controller.toggle(entryID: "m1", text: "Hello there.")
    #expect(voice.reads.map(\.voice) == ["", "spare"])
    voice.sound()
    await waitUntil { controller.phase(for: "m1") == .playing }
    controller.toggle(entryID: "m2", text: "The next reply too.")
    #expect(voice.reads.last?.voice == "spare")
  }

  @Test func aVoiceThatStopsAnsweringMidwaySaysSo() async {
    let voice = Voice()
    let clock = TestClock()
    let controller = ListenController(speech: voice.client, clock: clock)
    controller.toggle(entryID: "m1", text: "One. Two.")
    voice.sound()
    await waitUntil { controller.phase(for: "m1") == .playing }
    await clock.advance(by: .seconds(60))
    #expect(controller.phase(for: "m1") == .playing, "a long sentence is not silence")
    voice.reads[0].events.yield(.waiting)
    await Task.megaYield()
    await clock.advance(by: .seconds(10))
    #expect(controller.phase(for: "m1") == .failed)
  }

  @Test func aReadingThatEndsWithoutASoundIsAFailure() async {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    controller.toggle(entryID: "m1", text: "Hello there.")
    voice.finish()
    await waitUntil { controller.phase(for: "m1") == .failed }
  }

  @Test func aVolumeAtZeroIsSaid() async {
    let voice = Voice()
    voice.isSilenced = true
    let controller = ListenController(speech: voice.client)
    controller.toggle(entryID: "m1", text: "Hello there.")
    voice.sound()
    await waitUntil { controller.note(for: "m1") == "Your volume is all the way down." }
  }

  @Test func anAnswerThatReadsItselfEndsWithTheNextQuestionButATappedOneGoesOn() async {
    let voice = Voice()
    let controller = ListenController(speech: voice.client)
    controller.readFinished(entryID: "m1", text: "Done.")
    voice.sound()
    await waitUntil { controller.phase(for: "m1") == .playing }
    controller.stopReadingItself()
    #expect(controller.active == nil)
    controller.toggle(entryID: "m1", text: "Done.")
    controller.stopReadingItself()
    #expect(controller.phase(for: "m1") == .loading)
  }
}
