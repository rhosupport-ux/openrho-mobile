import AVFoundation
import Dependencies
import Foundation

/// One clip of sound that can be held, sped up and entered anywhere.
struct ReplySound {
  var play: @MainActor () -> Bool
  var pause: @MainActor () -> Void
  var stop: @MainActor () -> Void
  var setRate: @MainActor (Double) -> Void
  /// How much of it was heard, 0 to 1.
  var share: @MainActor () -> Double
  var enter: @MainActor (_ share: Double) -> Void
  /// Seconds at normal speed.
  var length: Double
}

/// A reply read by a maker on the computer, one sentence a call and the next
/// one asked for ahead. What came is kept: a jump back never costs twice. A
/// maker that doesn't answer says so in one sentence, and this device's own
/// voice reads on.
@MainActor
final class MakerReading {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  typealias MakeSound = @MainActor (_ audio: Data, _ ended: @escaping @MainActor (Bool) -> Void) throws -> ReplySound
  typealias Fallback = @MainActor (_ rest: [String], _ speed: Double) -> SpeechClient.Reading

  /// A maker that takes longer than this doesn't answer.
  static let patience: Duration = .seconds(20)

  private let pick: VoiceMakerPick
  private let server: OpenCodeServer
  private let client: ComputerSpeechClient
  private let makeSound: MakeSound
  private let fallback: Fallback
  private let clock: any Clock<Duration>
  private let continuation: AsyncThrowingStream<SpeechClient.Event, any Error>.Continuation
  private let events: AsyncThrowingStream<SpeechClient.Event, any Error>
  private let audio: MediaPlaybackAudio
  private let owner: AudioSessionOwner
  private var holder: AudioSessionOwner.Holder?
  private var interruptions: (any NSObjectProtocol)?

  private var place: ListenPlace
  private var speed: Double
  private var clips: [Int: Task<VoiceSpeechClip, any Error>] = [:]
  private var sound: (piece: Int, sound: ReplySound)?
  private var work: Task<Void, Never>?
  private var ticks: Task<Void, Never>?
  /// This device's own voice, once it took over.
  private var standIn: SpeechClient.Reading?
  /// The maker failed while the reading was held.
  private var failure: (any Error)?
  private var isHeld = false
  private var wasInterrupted = false
  private var isOver = false

  init(
    pieces: [String], pick: VoiceMakerPick, server: OpenCodeServer, speed: Double,
    client: ComputerSpeechClient, clock: any Clock<Duration> = ContinuousClock(),
    makeSound: @escaping MakeSound = ClipSound.make, fallback: @escaping Fallback
  ) {
    self.pick = pick
    self.server = server
    self.speed = speed
    self.client = client
    self.clock = clock
    self.makeSound = makeSound
    self.fallback = fallback
    place = ListenPlace(pieces: pieces)
    let (events, continuation) = AsyncThrowingStream<SpeechClient.Event, any Error>.makeStream()
    self.events = events
    self.continuation = continuation
    @Dependency(\.mediaPlaybackAudio) var audio
    @Dependency(\.audioSessionOwner) var owner
    self.audio = audio
    self.owner = owner
  }

  /// The controls hold the reading for as long as somebody has them.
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
    readOn()
    return SpeechClient.Reading(
      events: events,
      pause: { self.pause() },
      resume: { self.resume() },
      move: { self.move($0) },
      setSpeed: { self.setSpeed($0) }
    )
  }

  private func clip(_ piece: Int) -> Task<VoiceSpeechClip, any Error> {
    if let known = clips[piece] { return known }
    let asked = Task { [client, server, pick, text = place.pieces[piece]] in
      try await client.speak(server, VoiceSpeechRequest(maker: pick.maker, model: pick.model, voice: pick.voice, text: text))
    }
    clips[piece] = asked
    return asked
  }

  /// Reads the sentence the reading stands at, from its letter.
  private func readOn() {
    guard !isOver, !isHeld, standIn == nil else { return }
    work?.cancel()
    guard !place.isOver else { return continuation.finish() }
    let piece = place.piece
    let asked = clip(piece)
    // The maker's own silence, before the listener's patience ends.
    let late = Task {
      var waited: Duration = .zero
      while waited < Self.patience {
        guard (try? await clock.sleep(for: .seconds(5))) != nil, !isHeld else { return }
        waited += .seconds(5)
        continuation.yield(.waiting)
      }
      asked.cancel()
    }
    work = Task {
      defer { late.cancel() }
      do {
        let clip = try await asked.value
        guard !Task.isCancelled, !isOver else { return }
        try sounds(clip, piece: piece)
      } catch {
        guard !Task.isCancelled, !isOver else { return }
        clips[piece] = nil
        handOver(error)
      }
    }
  }

  private func sounds(_ clip: VoiceSpeechClip, piece: Int) throws {
    let made = try makeSound(clip.playable) { [weak self] whole in self?.ended(piece, whole: whole) }
    sound = (piece, made)
    made.setRate(speed)
    enter()
    if !isHeld { play() }
    if piece + 1 < place.pieces.count { _ = self.clip(piece + 1) }
  }

  /// Puts the clip where the reading stands.
  private func enter() {
    guard let sound else { return }
    let letters = place.pieces[sound.piece].utf16.count
    sound.sound.enter(letters == 0 ? 0 : Double(place.letter) / Double(letters))
  }

  private func play() {
    withSession { reading in
      guard !reading.isHeld, let sound = reading.sound?.sound else { return }
      guard sound.play() else { return reading.handOver(VoiceSpeechError.broken) }
      reading.continuation.yield(.sounding)
      reading.watch()
    }
  }

  private func watch() {
    ticks?.cancel()
    ticks = Task {
      while !Task.isCancelled {
        hear()
        guard (try? await clock.sleep(for: .milliseconds(250))) != nil else { return }
      }
    }
  }

  private func hear() {
    guard let sound, sound.piece == place.piece else { return }
    place.reach(sound.piece, Int(Double(place.pieces[sound.piece].utf16.count) * min(1, sound.sound.share())))
    continuation.yield(.reached(place.progress))
  }

  private func ended(_ piece: Int, whole: Bool) {
    guard !isOver, let sound, sound.piece == piece else { return }
    ticks?.cancel()
    self.sound = nil
    guard whole else { return handOver(VoiceSpeechError.broken) }
    place.measure(piece, from: 0, took: sound.sound.length, speed: 1)
    place.reach(piece + 1, 0)
    continuation.yield(.reached(place.progress))
    if !place.isOver { continuation.yield(.waiting) }
    readOn()
  }

  /// This device's own voice reads what is left, and one sentence says why.
  private func handOver(_ error: any Error) {
    guard !isOver, standIn == nil else { return }
    if isHeld {
      failure = error
      return
    }
    AppLog.voice.error("Voice maker reading failed: \(VoiceCallUserMessage.diagnosticSummary(for: error))")
    quiet()
    // Its session goes first, or the other voice would pause this reading.
    giveSession()
    continuation.yield(.note(VoiceMakerSay.reading(error, maker: pick.makerName)))
    let read = place.progress
    let rest = (place.piece ..< place.pieces.count).map(place.rest(of:))
    let other = fallback(rest, speed)
    standIn = other
    work = Task { [continuation] in
      do {
        for try await event in other.events {
          if case let .reached(part) = event {
            continuation.yield(.reached(read + part * (1 - read)))
          } else {
            continuation.yield(event)
          }
        }
        continuation.finish()
      } catch {
        continuation.finish(throwing: error)
      }
    }
  }

  private func pause() {
    if let standIn { return standIn.pause() }
    isHeld = true
    hear()
    ticks?.cancel()
    sound?.sound.pause()
  }

  private func resume() {
    if let standIn { return standIn.resume() }
    guard !isOver else { return }
    isHeld = false
    wasInterrupted = false
    if let failure {
      self.failure = nil
      handOver(failure)
    } else if sound != nil {
      play()
    } else {
      readOn()
    }
  }

  private func move(_ seconds: Double) {
    if let standIn { return standIn.move(seconds) }
    guard !isOver else { return }
    hear()
    place.move(seconds, speed: speed)
    continuation.yield(.reached(place.progress))
    guard !place.isOver else { return continuation.finish() }
    if place.piece == sound?.piece { return enter() }
    quiet()
    readOn()
  }

  private func setSpeed(_ speed: Double) {
    self.speed = speed
    if let standIn { return standIn.setSpeed(speed) }
    sound?.sound.setRate(speed)
  }

  /// A phone call or Siri takes the sound; it goes on by itself when iOS says
  /// so, else with the next tap. One the person paused stays paused.
  private func interrupted(ended: Bool, resumes: Bool) {
    guard !isOver, standIn == nil else { return }
    if !ended {
      wasInterrupted = wasInterrupted || !isHeld
      pause()
      continuation.yield(.paused)
    } else if wasInterrupted {
      wasInterrupted = false
      if resumes { resume() }
    }
  }

  /// A call, dictation or an audio file started: the reading waits at its word, without
  /// the audio session, and only the person's tap goes on.
  private func soundTaken() {
    guard !isOver, standIn == nil else { return }
    wasInterrupted = false
    pause()
    giveSession()
    continuation.yield(.paused)
  }

  private func giveSession() {
    guard let holder else { return }
    self.holder = nil
    audio.perform { holder.release() }
  }

  private func quiet() {
    work?.cancel()
    ticks?.cancel()
    sound?.sound.stop()
    sound = nil
  }

  private func withSession(_ body: @escaping @MainActor @Sendable (MakerReading) -> Void) {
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

  private func end() {
    guard !isOver else { return }
    isOver = true
    quiet()
    clips.values.forEach { $0.cancel() }
    clips = [:]
    if let interruptions { NotificationCenter.default.removeObserver(interruptions) }
    giveSession()
  }
}

/// `ReplySound` on the system's player.
@MainActor
final class ClipSound: NSObject, AVAudioPlayerDelegate {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private let player: AVAudioPlayer
  private let ended: @MainActor (Bool) -> Void

  private init(_ audio: Data, ended: @escaping @MainActor (Bool) -> Void) throws {
    player = try AVAudioPlayer(data: audio)
    self.ended = ended
    super.init()
    player.enableRate = true
    player.delegate = self
    player.prepareToPlay()
  }

  /// The closures keep it alive, as the player only knows its delegate weakly.
  static func make(_ audio: Data, ended: @escaping @MainActor (Bool) -> Void) throws -> ReplySound {
    let clip = try ClipSound(audio, ended: ended)
    let length = clip.player.duration
    return ReplySound(
      play: { clip.player.play() },
      pause: { clip.player.pause() },
      stop: {
        clip.player.delegate = nil
        clip.player.stop()
      },
      setRate: { clip.player.rate = Float($0) },
      share: { length > 0 ? clip.player.currentTime / length : 0 },
      enter: { clip.player.currentTime = min(max(0, $0), 1) * length },
      length: length
    )
  }

  nonisolated func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully whole: Bool) {
    Task { @MainActor in self.ended(whole) }
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_: AVAudioPlayer, error _: (any Error)?) {
    Task { @MainActor in self.ended(false) }
  }
}
