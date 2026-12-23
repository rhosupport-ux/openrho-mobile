import AVFoundation
import Dependencies
import Foundation
import Sharing
import SwiftUI

/// What a reply's Listen button does to the words: code fences collapse to a
/// sentence and the markdown skin comes off, so the synthesizer reads prose,
/// never punctuation. This is the voice delegator's canonical cleaner — one
/// way a reply becomes speech everywhere.
nonisolated enum ListenText {
  static func spoken(from markdown: String) -> String {
    VoiceSessionDelegator.spokenReply(from: markdown)
  }
}

/// Plays a synthesized clip; faked in tests. Pause and resume act on the
/// current clip; `play` returns when it finishes.
nonisolated struct ListenPlaybackBackend: Sendable {
  var play: @Sendable (_ id: UUID, _ wav: Data) async throws -> Void
  var pause: @MainActor @Sendable () -> Void
  var resume: @MainActor @Sendable () -> Void
  var stop: @MainActor @Sendable (_ id: UUID) -> Void
}

nonisolated extension ListenPlaybackBackend {
  static let live = Self(
    play: { id, data in try await ListenAudioPlayer.shared.play(id: id, data: data) },
    pause: { ListenAudioPlayer.shared.pause() },
    resume: { ListenAudioPlayer.shared.resume() },
    stop: { id in ListenAudioPlayer.shared.stop(id: id) }
  )
}

@MainActor
private final class ListenAudioPlayer: NSObject, AVAudioPlayerDelegate {
  fileprivate static let shared = ListenAudioPlayer()

  private var current: (id: UUID, player: AVAudioPlayer, continuation: CheckedContinuation<Void, any Error>)?

  func play(id: UUID, data: Data) async throws {
    try Task.checkCancellation()
    if let current { stop(id: current.id) }
    let audioPlayer = try AVAudioPlayer(data: data)
    audioPlayer.delegate = self
    audioPlayer.prepareToPlay()
    guard audioPlayer.play() else { throw ListenError.playback }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        if Task.isCancelled {
          audioPlayer.stop()
          audioPlayer.delegate = nil
          continuation.resume(throwing: CancellationError())
        } else {
          current = (id, audioPlayer, continuation)
        }
      }
    } onCancel: {
      Task { @MainActor in self.stop(id: id) }
    }
  }

  func pause() { current?.player.pause() }
  func resume() { current?.player.play() }

  func stop(id: UUID) {
    guard let current, current.id == id else { return }
    self.current = nil
    current.player.stop()
    current.player.delegate = nil
    current.continuation.resume(throwing: CancellationError())
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    // Only the player's identity crosses to the main actor: AVAudioPlayer isn't Sendable.
    let finished = ObjectIdentifier(player)
    Task { @MainActor in
      guard let current = self.current, ObjectIdentifier(current.player) == finished else { return }
      self.current = nil
      current.continuation.resume()
    }
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error _: (any Error)?) {
    let failed = ObjectIdentifier(player)
    Task { @MainActor in
      guard let current = self.current, ObjectIdentifier(current.player) == failed else { return }
      self.current = nil
      current.continuation.resume(throwing: ListenError.playback)
    }
  }
}

nonisolated enum ListenError: Error, Equatable, LocalizedError, Sendable {
  case playback
  case synthesis

  var errorDescription: String? {
    switch self {
    case .playback: "Couldn’t play the reply."
    case .synthesis: "Couldn’t read the reply aloud."
    }
  }
}

/// The one place a reply plays aloud. Owned by the transcript list and
/// injected into rows through the environment, like the inline audio player.
/// One clip at a time: a new tap stops the old. Listen never touches the
/// coding session — no delegation, no message, no agent.
@MainActor @Observable
final class ListenController {
  /// The app's controller, reached through `\.listen`; tests build their own
  /// with fakes.
  fileprivate static let shared = ListenController(speech: .liveValue)

  enum Phase: Equatable, Sendable {
    case loading
    case playing
    case paused
    case failed
  }

  /// The reply being read and how far it is; nil when idle.
  private(set) var active: (entryID: String, phase: Phase)?
  /// The voice and rate the cache key records: the one picked in Settings ›
  /// Voice, or the system's own.
  private var voiceID: String {
    @Shared(.listenVoice) var picked
    return picked.isEmpty ? "system" : picked
  }
  private let rate: Float = 0.5

  private let speech: SpeechClient
  private let cache: ListenCache
  private let backend: ListenPlaybackBackend
  /// The retained operation makes cancellation deterministic; its UUID fences
  /// delayed synthesis and playback callbacks from a replacement.
  private var operation: (id: UUID, task: Task<Void, Never>)?

  init(
    speech: SpeechClient,
    cache: ListenCache = ListenCache(),
    backend: ListenPlaybackBackend = .live
  ) {
    self.speech = speech
    self.cache = cache
    self.backend = backend
  }

  /// The button's state for a reply: nil (idle, a speaker), or its phase.
  func phase(for entryID: String) -> Phase? {
    active?.entryID == entryID ? active?.phase : nil
  }

  func toggle(entryID: String, text: String) {
    if let current = active, current.entryID == entryID {
      switch current.phase {
      case .playing:
        backend.pause()
        active = (entryID, .paused)
      case .paused:
        backend.resume()
        active = (entryID, .playing)
      case .loading:
        // Tapping while it prepares stops it.
        stop()
      case .failed:
        start(entryID: entryID, text: text)
      }
      return
    }
    start(entryID: entryID, text: text)
  }

  func stop() {
    cancelOperation()
    active = nil
  }

  private func cancelOperation() {
    guard let operation else { return }
    self.operation = nil
    operation.task.cancel()
    backend.stop(operation.id)
  }

  private func start(entryID: String, text: String) {
    cancelOperation()
    let id = UUID()
    active = (entryID, .loading)
    let key = ListenCache.key(messageID: entryID, text: text, voice: voiceID, rate: rate)
    let task = Task {
      do {
        try Task.checkCancellation()
        let wav: Data
        if let cached = cache.load(key: key) {
          wav = cached
        } else {
          let audio = try await speech.synthesize(id, text)
          guard operation?.id == id else { throw CancellationError() }
          wav = audio.wavData()
          cache.save(wav, key: key)
        }
        try Task.checkCancellation()
        guard operation?.id == id else { throw CancellationError() }
        active = (entryID, .playing)
        try await backend.play(id, wav)
        guard operation?.id == id else { return }
        operation = nil
        active = nil
      } catch is CancellationError {
        // A newer tap or stop owns its newer state. Cancellation of the current
        // operation itself (including empty speech) must not strand loading.
        guard operation?.id == id else { return }
        operation = nil
        active = nil
      } catch {
        guard operation?.id == id else { return }
        operation = nil
        active = (entryID, .failed)
      }
    }
    operation = (id, task)
  }
}

nonisolated struct ListenClient: Sendable {
  var controller: @MainActor @Sendable () -> ListenController
  var stop: @MainActor @Sendable () -> Void
}

nonisolated extension ListenClient: DependencyKey {
  static let liveValue = Self(
    controller: { ListenController.shared },
    stop: { ListenController.shared.stop() }
  )

  static let testValue = Self(
    controller: { ListenController(speech: .testValue, backend: .init(play: { _, _ in }, pause: {}, resume: {}, stop: { _ in })) },
    stop: {}
  )
}

nonisolated extension DependencyValues {
  var listen: ListenClient {
    get { self[ListenClient.self] }
    set { self[ListenClient.self] = newValue }
  }
}

extension EnvironmentValues {
  /// The transcript's Listen controller; nil outside a session's transcript.
  @Entry var listenController: ListenController? = nil
}
