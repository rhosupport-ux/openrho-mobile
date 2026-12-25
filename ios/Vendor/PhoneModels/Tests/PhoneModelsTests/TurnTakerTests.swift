import PhoneTurns
import Testing

struct TurnTakerTests {
  /// Feeds quarter seconds; returns what happened and at which piece.
  private func run(_ turns: inout TurnTaker, _ voices: [Double], answering: Bool = false) -> [Int: TurnTaker.Event] {
    var found: [Int: TurnTaker.Event] = [:]
    for (i, voice) in voices.enumerated() { found[i] = turns.hear(voice: voice, seconds: 0.25, whileAnswering: answering) }
    return found
  }

  @Test func aPauseInTheMiddleDoesNotEndTheTurn() {
    var turns = TurnTaker(settings: .init(pause: 0.75))
    #expect(run(&turns, [0, 0.9, 0.9, 0, 0, 0.9, 0, 0, 0]) == [1: .started, 8: .ended])
  }

  @Test func aLongerPauseSliderWaitsLonger() {
    var turns = TurnTaker(settings: .init(pause: 1.5))
    #expect(run(&turns, [0.9, 0, 0, 0, 0, 0, 0]) == [0: .started, 6: .ended])
  }

  @Test func aCoughDoesNotCutTheAnswerOff() {
    var turns = TurnTaker(settings: .init(cutIn: 0.5))
    #expect(run(&turns, [0.9, 0, 0.9, 0], answering: true).isEmpty)
    #expect(run(&turns, [0.9, 0.9], answering: true) == [1: .cutIn])
  }

  @Test func theSpeechSliderDecidesWhatIsAVoice() {
    var strict = TurnTaker(settings: .init(speech: 0.8))
    var open = TurnTaker(settings: .init(speech: 0.3))
    #expect(run(&strict, [0.5, 0.5]).isEmpty)
    #expect(run(&open, [0.5, 0.5]) == [0: .started])
  }

  @Test func aVoiceNearTheLineDoesNotFlicker() {
    var turns = TurnTaker(settings: .init(pause: 0.5))
    #expect(run(&turns, [0.6, 0.4, 0.4, 0.4, 0.4, 0.6]) == [0: .started])
  }
}
