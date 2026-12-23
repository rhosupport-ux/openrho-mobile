/// Decides who has the floor in a call, from how likely each piece of sound is a voice.
public struct TurnTaker: Sendable, Equatable {
  /// The person's three sliders. They mean something only while this decides the turns.
  public struct Settings: Sendable, Equatable, Codable {
    /// How sure the detector must be that a sound is speech, 0 to 1. Lower hears quieter voices, and more noise.
    public var speech: Double
    /// Seconds of quiet that end the person's turn.
    public var pause: Double
    /// Seconds the person must speak to cut in while the answer is being spoken.
    public var cutIn: Double

    public init(speech: Double = 0.5, pause: Double = 0.8, cutIn: Double = 0.5) {
      self.speech = speech
      self.pause = pause
      self.cutIn = cutIn
    }
  }

  public enum Event: Sendable, Equatable {
    case started
    /// The person speaks over the answer: the mouth stops at once.
    case cutIn
    case ended
  }

  public var settings: Settings
  public private(set) var personSpeaks = false
  private var voiced = 0.0
  private var quiet = 0.0

  public init(settings: Settings = .init()) { self.settings = settings }

  /// - Parameter voice: how likely this piece of sound is a voice, 0 to 1.
  public mutating func hear(voice: Double, seconds: Double, whileAnswering: Bool) -> Event? {
    // Silero's own rule: speech ends 0.15 below where it begins, so a voice near the line doesn't flicker.
    let isVoice = voice >= settings.speech
    let isQuiet = voice < max(settings.speech - 0.15, 0.01)
    guard personSpeaks else {
      if isQuiet { voiced = 0 }
      guard isVoice else { return nil }
      voiced += seconds
      guard !whileAnswering || voiced >= settings.cutIn else { return nil }
      personSpeaks = true
      quiet = 0
      return whileAnswering ? .cutIn : .started
    }
    if isVoice {
      quiet = 0
    } else if isQuiet || quiet > 0 {
      quiet += seconds
    }
    guard quiet >= settings.pause else { return nil }
    reset()
    return .ended
  }

  /// The microphone went off, or another part ended the turn.
  public mutating func reset() {
    personSpeaks = false
    voiced = 0
    quiet = 0
  }
}
