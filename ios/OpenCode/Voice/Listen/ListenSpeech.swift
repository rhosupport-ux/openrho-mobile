import AVFoundation
import Dependencies
import Foundation
import Synchronization

/// Turns a reply's sentences into sound. The live one is this device's own
/// voices; another engine takes its place by making `Reading`s.
nonisolated struct SpeechClient: Sendable {
  enum Event: Equatable, Sendable {
    /// Sound started, or went on after a pause.
    case sounding
    /// Between two sentences.
    case waiting
    /// Held, by the person or by iOS (a phone call).
    case paused
    /// How much of the reply was read, 0 to 1.
    case reached(Double)
    /// A maker on the computer read nothing: one sentence to say, and this
    /// phone's own voice reads the rest.
    case note(String)
  }

  /// One reply being read.
  struct Reading: Sendable {
    /// Ends after the last sentence, or throws why there was no sound. Ending
    /// the iteration stops the voice.
    var events: AsyncThrowingStream<Event, any Error>
    var pause: @MainActor @Sendable () -> Void
    var resume: @MainActor @Sendable () -> Void
    /// About so many seconds on, or back.
    var move: @MainActor @Sendable (_ seconds: Double) -> Void = { _ in }
    var setSpeed: @MainActor @Sendable (Double) -> Void = { _ in }
  }

  /// Reads `pieces` in order with `voice`, a system identifier (empty: the voice
  /// iOS picks), at `speed`.
  var read: @MainActor @Sendable (_ pieces: [String], _ voice: String, _ speed: Double) -> Reading
  /// A voice to try when `voice` made no sound.
  var another: @Sendable (_ voice: String) async -> String? = { _ in nil }
  /// The volume is all the way down.
  var isSilenced: @MainActor @Sendable () -> Bool = { false }

  /// iOS's rate has no unit: `ListenSpeechAdapterTests` measures what each one gives.
  static func rate(at speed: Double) -> Float {
    AVSpeechUtteranceDefaultSpeechRate + Float((speed - 1) / 6)
  }
}

nonisolated extension SpeechClient: DependencyKey {
  static let liveValue = Self(
    read: { pieces, voice, speed in
      if let (server, pick) = VoiceMakerChoices.pick(.speaks) {
        @Dependency(\.computerSpeech) var computerSpeech
        return MakerReading(
          pieces: pieces, pick: pick, server: server, speed: speed, client: computerSpeech,
          fallback: { rest, speed in onPhone(rest, voice: voice, speed: speed) }
        ).start()
      }
      return onPhone(pieces, voice: voice, speed: speed)
    },
    another: { voice in
      if !voice.isEmpty { return "" }
      let automatic = AVSpeechSynthesisVoice(language: nil)?.identifier
      return await ListenVoice.installed().first { $0.id != automatic }?.id
    },
    isSilenced: { AVAudioSession.sharedInstance().outputVolume == 0 }
  )

  /// This device reads: with the voice the person downloaded, or one of iOS's.
  @MainActor
  static func onPhone(
    _ pieces: [String], voice: String, speed: Double, client: ComputerSpeechClient = PhoneVoice.live,
    makeSound: @escaping MakerReading.MakeSound = ClipSound.make
  ) -> Reading {
    guard voice == PhoneVoice.id else { return SystemReading(pieces: pieces, voice: voice, speed: speed).start() }
    return MakerReading(
      pieces: pieces, pick: PhoneVoice.pick, server: PhoneVoice.phone, speed: speed, client: client, makeSound: makeSound,
      fallback: { rest, speed in SystemReading(pieces: rest, voice: "", speed: speed).start() }
    ).start()
  }

  static let testValue = Self(
    read: { _, _, _ in Reading(events: AsyncThrowingStream { $0.finish() }, pause: {}, resume: {}) }
  )
}

nonisolated extension DependencyValues {
  var speech: SpeechClient {
    get { self[SpeechClient.self] }
    set { self[SpeechClient.self] = newValue }
  }
}

nonisolated enum ListenError: Error, Equatable, Sendable {
  /// iOS gave no audio session, such as during a phone call.
  case audioBusy
  /// The voice never made a sound.
  case noSound
}

/// One reply on the system's synthesizer. Its own synthesizer, so one that
/// stopped answering takes nothing with it. It speaks straight to the speaker:
/// rendering the reply to a file first kept a long one silent until the end.
@MainActor
private final class SystemReading: NSObject, AVSpeechSynthesizerDelegate {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private let synthesizer = AVSpeechSynthesizer()
  private let voice: AVSpeechSynthesisVoice?
  private var speed: Double
  /// What the synthesizer was given last, and where: any other utterance is an old one.
  private nonisolated struct Said {
    var place: ListenPlace
    var utterances: [ObjectIdentifier: (piece: Int, from: Int)] = [:]
    var began = ContinuousClock.now
    var speed = 1.0
  }
  private nonisolated let said: Mutex<Said>
  private var utterances: [AVSpeechUtterance] = []
  private nonisolated let continuation: AsyncThrowingStream<SpeechClient.Event, any Error>.Continuation
  private let events: AsyncThrowingStream<SpeechClient.Event, any Error>
  private let audio: MediaPlaybackAudio
  private let owner: AudioSessionOwner
  private var holder: AudioSessionOwner.Holder?
  private var interruptions: (any NSObjectProtocol)?
  private var isHeld = false
  /// It moved while held, so going on starts anew.
  private var hasMoved = false
  private var wasInterrupted = false
  private var isOver = false

  init(pieces: [String], voice identifier: String, speed: Double) {
    // Nil (none picked, or since removed from this device) is the system's own voice.
    voice = identifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: identifier)
    self.speed = speed
    said = Mutex(Said(place: ListenPlace(pieces: pieces)))
    let (events, continuation) = AsyncThrowingStream<SpeechClient.Event, any Error>.makeStream()
    self.events = events
    self.continuation = continuation
    @Dependency(\.mediaPlaybackAudio) var audio
    @Dependency(\.audioSessionOwner) var owner
    self.audio = audio
    self.owner = owner
    super.init()
    synthesizer.delegate = self
  }

  func start() -> SpeechClient.Reading {
    continuation.onTermination = { _ in
      Task { @MainActor in self.end() }
    }
    interruptions = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
    ) { [weak self] note in
      let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
      let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
      Task { @MainActor in self?.interrupted(ended: type == .ended, resumes: options.contains(.shouldResume)) }
    }
    withSession { $0.speak() }
    return SpeechClient.Reading(
      events: events,
      pause: { self.pause() },
      resume: { self.resume() },
      move: { seconds in self.anew { $0.move(seconds, speed: self.speed) } },
      setSpeed: { speed in self.anew { _ in self.speed = speed } }
    )
  }

  /// A phone call or Siri takes the sound: the reading shows as paused, and goes on by
  /// itself when iOS says so, else with the next tap. One the person paused stays paused.
  private func interrupted(ended: Bool, resumes: Bool) {
    guard !isOver else { return }
    if !ended {
      wasInterrupted = wasInterrupted || !isHeld
      isHeld = true
      synthesizer.pauseSpeaking(at: .immediate)
      continuation.yield(.paused)
    } else if wasInterrupted {
      wasInterrupted = false
      if resumes { resume() }
    }
  }

  /// A call, dictation or an audio file started: the reading waits at its word, without
  /// the audio session, and only the person's tap goes on.
  private func soundTaken() {
    guard !isOver else { return }
    isHeld = true
    wasInterrupted = false
    anew { _ in }
    giveSession()
    continuation.yield(.paused)
  }

  private func giveSession() {
    guard let holder else { return }
    self.holder = nil
    audio.perform { holder.release() }
  }

  private func pause() {
    isHeld = true
    synthesizer.pauseSpeaking(at: .immediate)
  }

  private func resume() {
    isHeld = false
    wasInterrupted = false
    withSession { reading in
      if reading.hasMoved { reading.speak() } else { reading.synthesizer.continueSpeaking() }
    }
  }

  /// The synthesizer reads what it was given: a change stops it and reads on from the new place.
  private func anew(_ change: (inout ListenPlace) -> Void) {
    guard !isOver else { return }
    let place = said.withLock { said in
      said.utterances = [:]
      return said.place
    }
    synthesizer.stopSpeaking(at: .immediate)
    var moved = place
    change(&moved)
    said.withLock { [moved] in $0.place = moved }
    continuation.yield(.reached(moved.progress))
    if moved.isOver { continuation.finish() } else if isHeld { hasMoved = true } else { speak() }
  }

  /// Holds the audio session, then goes on. Its playback category also sounds with the
  /// ring switch on silent. A resume asks again: a phone call or Siri switched it off.
  private func withSession(_ body: @escaping @MainActor @Sendable (SystemReading) -> Void) {
    let holder = holder ?? owner.holder(deactivate: audio.deactivate) { [weak self] in
      Task { @MainActor in self?.soundTaken() }
    }
    self.holder = holder
    audio.perform { [owner, audio, continuation] in
      do {
        try holder.activate { try audio.activate(owner.activeCount > 1) }
        Task { @MainActor in
          if !self.isOver, self.holder === holder { body(self) }
        }
      } catch is CancellationError {
        // Over, or something else took the sound meanwhile.
      } catch {
        AppLog.voice.error("Listen got no audio session: \((error as NSError).code)")
        continuation.finish(throwing: ListenError.audioBusy)
      }
    }
  }

  private func speak() {
    hasMoved = false
    let place = said.withLock { $0.place }
    guard !place.isOver else { return continuation.finish() }
    var given: [ObjectIdentifier: (piece: Int, from: Int)] = [:]
    utterances = (place.piece ..< place.pieces.count).map { piece in
      let utterance = AVSpeechUtterance(string: place.rest(of: piece))
      utterance.voice = voice
      utterance.rate = SpeechClient.rate(at: speed)
      given[ObjectIdentifier(utterance)] = (piece, piece == place.piece ? place.letter : 0)
      return utterance
    }
    said.withLock { [given, speed] in
      $0.utterances = given
      $0.speed = speed
    }
    for utterance in utterances { synthesizer.speak(utterance) }
  }

  /// Where a current utterance stands, after `change`; nil for one that was replaced.
  private nonisolated func now(
    _ utterance: AVSpeechUtterance, _ change: (inout Said, (piece: Int, from: Int)) -> Void = { _, _ in }
  ) -> ListenPlace? {
    let id = ObjectIdentifier(utterance)
    return said.withLock { said in
      guard let at = said.utterances[id] else { return nil }
      change(&said, at)
      return said.place
    }
  }

  private func end() {
    guard !isOver else { return }
    isOver = true
    if let interruptions { NotificationCenter.default.removeObserver(interruptions) }
    synthesizer.delegate = nil
    synthesizer.stopSpeaking(at: .immediate)
    giveSession()
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    let place = now(utterance) { said, at in
      said.began = .now
      said.place.reach(at.piece, at.from)
    }
    guard let place else { return }
    continuation.yield(.sounding)
    continuation.yield(.reached(place.progress))
  }

  nonisolated func speechSynthesizer(
    _: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance
  ) {
    let place = now(utterance) { said, at in said.place.reach(at.piece, at.from + range.location) }
    if let place { continuation.yield(.reached(place.progress)) }
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
    if now(utterance) != nil { continuation.yield(.sounding) }
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
    if now(utterance) != nil { continuation.yield(.paused) }
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    let place = now(utterance) { said, at in
      let took = said.began.duration(to: .now) / .seconds(1)
      said.place.measure(at.piece, from: at.from, took: took, speed: said.speed)
      said.place.reach(at.piece + 1, 0)
    }
    guard let place else { return }
    continuation.yield(.reached(place.progress))
    if place.isOver { continuation.finish() } else { continuation.yield(.waiting) }
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    if now(utterance) != nil { continuation.finish(throwing: CancellationError()) }
  }
}
