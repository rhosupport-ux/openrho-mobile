import Dependencies
import Foundation
import Sharing
import SwiftUI

/// The one place a reply is read aloud. Owned by the transcript list and
/// injected into rows through the environment, like the inline audio player.
/// One reply at a time: a new tap stops the old. Listen never touches the
/// coding session — no delegation, no message, no agent.
@MainActor @Observable
final class ListenController {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  /// The app's controller, reached through `\.listen`; tests build their own
  /// with fakes.
  fileprivate static let shared = ListenController(speech: .liveValue)

  enum Phase: Equatable, Sendable {
    case loading
    case playing
    case paused
    case failed
  }

  /// No sound for this long says what is going on; for `patience`, the reading
  /// stops and says why. A tap never waits on silence.
  static let quiet: Duration = .milliseconds(1500)
  static let patience: Duration = .seconds(10)

  /// The reply being read and how far it is; nil when idle.
  private(set) var active: (entryID: String, phase: Phase)?
  private var words: String?
  /// How much of it was read, 0 to 1. Its own property: it moves with every word.
  private(set) var progress = 0.0

  private let speech: SpeechClient
  private let clock: any Clock<Duration>
  /// Reads in place of the person's pick after that one made no sound.
  private var standIn: (pick: String, voice: String)?
  private var reading: SpeechClient.Reading?
  private var hearing: Task<Void, Never>?
  private var silence: Task<Void, Never>?
  private var sounded = false
  private var startedItself = false
  /// Why this device's own voice reads in place of the picked maker, for as long as it does.
  private var standInNote: String?
  /// Fences a stopped reading's late events from the one that replaced it.
  private var generation = 0

  init(speech: SpeechClient, clock: any Clock<Duration> = ContinuousClock()) {
    self.speech = speech
    self.clock = clock
  }

  /// The button's state for a reply: nil (idle, a speaker), or its phase.
  func phase(for entryID: String) -> Phase? {
    active?.entryID == entryID ? active?.phase : nil
  }

  /// What to say beside a reply's button: why there is no sound, or not yet.
  func note(for entryID: String) -> String? {
    active?.entryID == entryID ? words : nil
  }

  func toggle(entryID: String, text: String) {
    guard let current = active, current.entryID == entryID else { return start(entryID: entryID, text: text) }
    switch current.phase {
    case .playing:
      reading?.pause()
      hold()
    case .paused:
      active = (entryID, .playing)
      watchSilence()
      reading?.resume()
    case .loading:
      // Tapping while it prepares stops it.
      stop()
    case .failed:
      start(entryID: entryID, text: text)
    }
  }

  /// The play bar's jumps: about so many seconds on, or back.
  func move(_ seconds: Double) {
    reading?.move(seconds)
    if active?.phase == .playing { watchSilence() }
  }

  /// The play bar's speed: the next one, kept for the next reply.
  func faster() {
    @Shared(.listenSpeed) var speed
    let next = ListenPlace.faster(speed)
    $speed.withLock { $0 = next }
    reading?.setSpeed(next)
    if active?.phase == .playing { watchSilence() }
  }

  func stop() {
    end()
    active = nil
  }

  /// Read Answers Aloud: the answer that just finished takes over from any other.
  func readFinished(entryID: String, text: String) {
    start(entryID: entryID, text: text)
    startedItself = active != nil
  }

  /// The person asked something new: an answer that reads by itself ends.
  func stopReadingItself() {
    if startedItself { stop() }
  }

  private func end() {
    generation += 1
    hearing?.cancel()
    silence?.cancel()
    reading = nil
    sounded = false
    startedItself = false
    standInNote = nil
    words = nil
  }

  private func hold() {
    silence?.cancel()
    words = nil
    if let entryID = active?.entryID { active = (entryID, .paused) }
  }

  private func say(_ text: String) {
    words = text
    AccessibilityNotification.Announcement(text).post()
  }

  private func start(entryID: String, text: String) {
    end()
    let pieces = ListenText.pieces(of: text)
    guard !pieces.isEmpty else {
      active = nil
      return
    }
    @Shared(.listenVoice) var picked
    @Shared(.listenSpeed) var speed
    let voice = standIn?.pick == picked ? standIn?.voice ?? picked : picked
    AppLog.voice.notice(
      "Listen: \(pieces.count) sentences, \(text.count) characters, \(voice.isEmpty ? "automatic" : "chosen") voice"
    )
    active = (entryID, .loading)
    progress = 0
    let mine = generation
    let began = ContinuousClock.now
    let reading = speech.read(pieces, voice, speed)
    self.reading = reading
    watchSilence()
    hearing = Task {
      do {
        for try await event in reading.events {
          guard generation == mine else { return }
          switch event {
          case .sounding:
            if !sounded { AppLog.voice.notice("Listen sounds after \((ContinuousClock.now - began).description)") }
            sounded = true
            silence?.cancel()
            active = (entryID, .playing)
            words = speech.isSilenced() ? "Your volume is all the way down." : standInNote
          case .waiting:
            watchSilence()
          case .paused:
            hold()
          case let .reached(part):
            progress = part
          case let .note(text):
            standInNote = text
            say(text)
          }
        }
        guard generation == mine, !Task.isCancelled else { return }
        guard sounded else { return fail(.noSound) }
        AppLog.voice.notice("Listen finished after \((ContinuousClock.now - began).description)")
        stop()
      } catch {
        guard generation == mine else { return }
        if let error = error as? ListenError { fail(error) } else { stop() }
      }
    }
  }

  /// Runs until the next sound, or a pause.
  private func watchSilence() {
    silence?.cancel()
    let mine = generation
    silence = Task {
      try? await clock.sleep(for: Self.quiet)
      guard generation == mine, !Task.isCancelled else { return }
      say("Getting the voice ready…")
      try? await clock.sleep(for: Self.patience - Self.quiet)
      guard generation == mine, !Task.isCancelled else { return }
      fail(.noSound)
    }
  }

  private func fail(_ error: ListenError) {
    guard let entryID = active?.entryID else { return }
    AppLog.voice.error("Listen failed: \(String(describing: error)), \(sounded ? "midway" : "before any sound")")
    end()
    active = (entryID, .failed)
    switch error {
    case .audioBusy:
      say("A call has the sound. Tap ! to retry.")
    case .noSound:
      say("No sound. Tap ! for another voice.")
      @Shared(.listenVoice) var picked
      let pick = picked
      if standIn?.pick == pick {
        standIn = nil
      } else {
        Task {
          if let voice = await speech.another(pick) { standIn = (pick, voice) }
        }
      }
    }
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
    controller: { ListenController(speech: .testValue) },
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
