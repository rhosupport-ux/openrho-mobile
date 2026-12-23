import AVFoundation
import Dependencies
import Foundation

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
  }

  /// One reply being read.
  struct Reading: Sendable {
    /// Ends after the last sentence, or throws why there was no sound. Ending
    /// the iteration stops the voice.
    var events: AsyncThrowingStream<Event, any Error>
    var pause: @MainActor @Sendable () -> Void
    var resume: @MainActor @Sendable () -> Void
  }

  /// Reads `pieces` in order with `voice`, a system identifier (empty: the voice
  /// iOS picks).
  var read: @MainActor @Sendable (_ pieces: [String], _ voice: String) -> Reading
  /// A voice to try when `voice` made no sound.
  var another: @Sendable (_ voice: String) async -> String? = { _ in nil }
  /// The volume is all the way down.
  var isSilenced: @MainActor @Sendable () -> Bool = { false }
}

nonisolated extension SpeechClient: DependencyKey {
  static let liveValue = Self(
    read: { SystemReading(pieces: $0, voice: $1).start() },
    another: { voice in
      if !voice.isEmpty { return "" }
      let automatic = AVSpeechSynthesisVoice(language: nil)?.identifier
      return await ListenVoice.installed().first { $0.id != automatic }?.id
    },
    isSilenced: { AVAudioSession.sharedInstance().outputVolume == 0 }
  )

  static let testValue = Self(
    read: { _, _ in Reading(events: AsyncThrowingStream { $0.finish() }, pause: {}, resume: {}) }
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
  private let synthesizer = AVSpeechSynthesizer()
  private let utterances: [AVSpeechUtterance]
  private nonisolated let last: ObjectIdentifier?
  private nonisolated let continuation: AsyncThrowingStream<SpeechClient.Event, any Error>.Continuation
  private let events: AsyncThrowingStream<SpeechClient.Event, any Error>
  private let audio: MediaPlaybackAudio
  private let owner: AudioSessionOwner
  private let holder: AudioSessionOwner.Holder
  private var isOver = false

  init(pieces: [String], voice identifier: String) {
    // Nil (none picked, or since removed from this device) is the system's own voice.
    let voice = identifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: identifier)
    utterances = pieces.map {
      let utterance = AVSpeechUtterance(string: $0)
      utterance.voice = voice
      return utterance
    }
    last = utterances.last.map { ObjectIdentifier($0) }
    let (events, continuation) = AsyncThrowingStream<SpeechClient.Event, any Error>.makeStream()
    self.events = events
    self.continuation = continuation
    @Dependency(\.mediaPlaybackAudio) var audio
    @Dependency(\.audioSessionOwner) var owner
    self.audio = audio
    self.owner = owner
    // A call, dictation or an audio file that starts takes the sound over.
    holder = owner.holder(deactivate: audio.deactivate) { continuation.finish(throwing: CancellationError()) }
    super.init()
    synthesizer.delegate = self
  }

  func start() -> SpeechClient.Reading {
    continuation.onTermination = { _ in
      Task { @MainActor in self.end() }
    }
    // The session's playback category also sounds with the ring switch on silent.
    audio.perform { [holder, owner, audio, continuation] in
      do {
        try holder.activate { try audio.activate(owner.activeCount > 1) }
        Task { @MainActor in self.speak() }
      } catch is CancellationError {
        continuation.finish(throwing: CancellationError())
      } catch {
        AppLog.voice.error("Listen got no audio session: \((error as NSError).code)")
        continuation.finish(throwing: ListenError.audioBusy)
      }
    }
    return SpeechClient.Reading(
      events: events,
      pause: { _ = self.synthesizer.pauseSpeaking(at: .immediate) },
      resume: { _ = self.synthesizer.continueSpeaking() }
    )
  }

  private func speak() {
    guard !isOver else { return }
    guard !utterances.isEmpty else { return continuation.finish() }
    for utterance in utterances { synthesizer.speak(utterance) }
  }

  private func end() {
    guard !isOver else { return }
    isOver = true
    synthesizer.delegate = nil
    synthesizer.stopSpeaking(at: .immediate)
    audio.perform { [holder] in holder.release() }
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didStart _: AVSpeechUtterance) {
    continuation.yield(.sounding)
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didContinue _: AVSpeechUtterance) {
    continuation.yield(.sounding)
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didPause _: AVSpeechUtterance) {
    continuation.yield(.paused)
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    if ObjectIdentifier(utterance) == last { continuation.finish() } else { continuation.yield(.waiting) }
  }

  nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didCancel _: AVSpeechUtterance) {
    continuation.finish(throwing: CancellationError())
  }
}
