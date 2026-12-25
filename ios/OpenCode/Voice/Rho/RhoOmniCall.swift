// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
import Dependencies
import Foundation

// rhobear-omni: RHOBEAR's own voice. The sound runs through a LiveKit room
// (`RhoOmniRoom`); these are the words between that room and the call, free of
// LiveKit so the call is tested without it.

/// What the call asks of the room. Turns and barge-in are decided on Rho's side.
nonisolated enum RhoOmniCommand: Equatable, Sendable {
  case appendAudio(Data)
  /// The answer to a `functionCall`, or `{"error": …}`.
  case functionOutput(callID: String, output: String)
  /// A chat Rho wrote into has answered: he says it when nobody is speaking.
  case chatAnswered(chat: String, title: String, text: String)
}

nonisolated enum RhoOmniServerEvent: Equatable, Sendable {
  /// The person's words so far; `text` is the whole utterance.
  case inputTranscript(utteranceID: String, text: String, final: Bool)
  case outputTranscriptDelta(responseID: String, delta: String)
  case responseDone(responseID: String)
  /// Rho's voice, PCM16 24 kHz mono, without a break while the room is open.
  case outputAudio(Data)
  /// Rho asks for one of `RhoOmniChats.methods`.
  case functionCall(callID: String, name: String, arguments: RealtimeJSON)
  case linkQuality(poor: Bool)
  /// `recoverable`: the line is gone, the call isn't; it is joined again by its ID.
  case closed(reason: String, recoverable: Bool)
}

/// One call's room: what happens in it, what the call asks of it.
nonisolated struct RhoOmniConnection: VoiceSocketConnection {
  var events: AsyncThrowingStream<RhoOmniServerEvent, any Error>
  var send: @Sendable (RhoOmniCommand) async throws -> Void
  var close: @Sendable () async -> Void
}

/// Joins the room `POST /v1/voice/session` named.
nonisolated struct RhoOmniClient: Sendable {
  var connect: @Sendable (_ session: RhoVoiceSession) async throws -> RhoOmniConnection
}

nonisolated extension RhoOmniClient: DependencyKey {
  static let liveValue = Self(connect: { try await RhoOmniRoom.join($0) })
  static let testValue = Self(connect: { _ in
    RhoOmniConnection(events: .finished(), send: { _ in }, close: {})
  })
}

nonisolated extension DependencyValues {
  var rhoOmni: RhoOmniClient {
    get { self[RhoOmniClient.self] }
    set { self[RhoOmniClient.self] = newValue }
  }
}

/// RHOBEAR Omni: Rho's side owns turns, cut-in, the thinking and the voice,
/// and the room owns the network. So there is nothing to rotate or cancel
/// here: this turns what the room says into the call's events, and joins the
/// same call again when the line is really gone.
actor RhoOmniCallCoordinator: VoiceSessionCoordinator {
  typealias Connection = RhoOmniConnection
  typealias PendingAppend = Never

  let timing: VoiceCallTiming
  let diagnostics: DiagnosticsRecorder
  var lifecycle = VoiceSessionLifecycle<RhoOmniConnection, Never>()
  /// No call ends by the clock: only a hang-up, a line that is really gone, or used-up credit.
  var defaultSessionLimit: TimeInterval { .infinity }
  var defaultDiagnosticDomain: String { "RhoOmni" }
  var expiredDiagnosticDomain: String { "RhoOmniExpired" }
  /// One call per account: a second room beside the first would end it.
  var canSwapToStandby: Bool { false }

  /// Rho's pauses between words are still his turn.
  private static let speechHangoverMilliseconds = 300

  private var voiceID: String?
  private var omni: RhoOmniClient?
  private var rhobear: RhoVoiceClient?
  private var voiceSessionID: String?
  private var openCalls: Set<String> = []
  /// The person's utterance already begun, so each one interrupts once.
  private var utterance: String?
  private var partial: [String: String] = [:]
  private var said: [String: String] = [:]
  private var speaking: String?
  private var hangover = 0
  private var isMuted = false
  private var isInterrupted = false

  init(timing: VoiceCallTiming = .live, diagnostics: DiagnosticsRecorder = .shared) {
    self.timing = timing
    self.diagnostics = diagnostics
  }

  func start(
    config: RealtimeSessionConfig,
    omni: RhoOmniClient,
    rhobear: RhoVoiceClient,
    audio audioClient: VoiceAudioClient
  ) async throws -> AsyncThrowingStream<VoiceCallEvent, any Error> {
    self.omni = omni
    self.rhobear = rhobear
    voiceID = config.rhoVoiceID
    do {
      let events = try await startAudioThenSocket(atEar: config.isAtEar, audio: audioClient)
      await joined()
      return events
    } catch {
      await leave()
      throw error
    }
  }

  func open(seeded: Bool) async throws -> Socket {
    guard let omni, let rhobear else { throw RealtimeClientError.closed("The voice connection is closed.") }
    return try await openSocket(seeded: seeded) {
      let session: RhoVoiceSession
      if seeded, let before = voiceSessionID {
        do {
          session = try await rhobear.resumeSession(before)
        } catch let error as RhoVoiceError where error.isOver {
          // It ended while this phone was away: over, not broken.
          await finish(error: nil)
          throw error
        }
      } else {
        session = try await rhobear.createSession(voiceID)
      }
      voiceSessionID = session.id
      return try await omni.connect(session)
    }
  }

  func activate(_ socket: Socket) async {
    active = socket
    retireSessionState()
    await joined()
  }

  /// In the room is on the line: there is no hello to wait for, and the
  /// token's own minute is not the call's.
  private func joined() async {
    guard active != nil else { return }
    await noteSessionConfirmed(expiresAt: nil)
    active?.attached = true
    noteSocketAttached(resetLinkQuality: true)
  }

  func retireSessionState() {
    openCalls.removeAll()
    utterance = nil
    partial.removeAll()
    said.removeAll()
    speaking = nil
    hangover = 0
  }

  func forwardCapture(_ chunk: Data) async {
    guard !isMuted, let connection else { return }
    try? await connection.send(.appendAudio(chunk))
  }

  func handle(_ event: VoiceAudioEvent) async {
    switch event {
    case .playbackDrained: continuation?.yield(.assistantPlaybackFinished)
    case .interrupted:
      isInterrupted = true
      continuation?.yield(.audioInterrupted)
    case .resumed:
      isInterrupted = false
      continuation?.yield(.audioResumed)
    case .routeChanged: continuation?.yield(.routeChanged)
    case .mediaServicesReset:
      continuation?.yield(.serviceError("Audio was reset by the system. Start the call again."))
      await finish(error: nil)
    }
  }

  func handle(_ event: RhoOmniServerEvent, socket id: Int) async {
    guard !finished, active?.id == id else { return }
    switch event {
    case let .inputTranscript(utteranceID, text, final):
      if utterance != utteranceID {
        utterance = utteranceID
        continuation?.yield(.userSpeechStarted)
      }
      if final {
        partial[utteranceID] = nil
        continuation?.yield(.userTranscript(itemID: utteranceID, text: text, final: true))
      } else {
        let before = partial[utteranceID] ?? ""
        partial[utteranceID] = text
        let news = text.hasPrefix(before) ? String(text.dropFirst(before.count)) : text
        if !news.isEmpty { continuation?.yield(.userTranscript(itemID: utteranceID, text: news, final: false)) }
      }

    case let .outputTranscriptDelta(responseID, delta):
      speaking = responseID
      said[responseID, default: ""] += delta
      continuation?.yield(.assistantDelta(itemID: responseID, delta: delta))

    case let .responseDone(responseID):
      continuation?.yield(.assistantDone(itemID: responseID, text: said.removeValue(forKey: responseID) ?? ""))

    case let .outputAudio(pcm):
      guard pcm.count >= 2, !isInterrupted else { return }
      if PCM.hasSpeechEnergy(pcm) {
        hangover = Self.speechHangoverMilliseconds
      } else {
        guard hangover > 0 else { return }
        hangover -= max(1, pcm.count / 2 * 1_000 / Int(PCM.sampleRate))
      }
      await audio?.enqueue(pcm, speaking)

    case let .functionCall(callID, name, arguments):
      openCalls.insert(callID)
      continuation?.yield(.functionCall(callID: callID, name: name, arguments: arguments))

    case let .linkQuality(poor):
      setLinkPoor(poor)

    case let .closed(reason, recoverable):
      voiceLog.notice("Omni room closed: \(reason)")
      // Rho said why before he hung up: the call is over, not broken.
      if recoverable {
        await socketLost(id, .expired(reason))
      } else {
        await finish(error: nil)
      }
    }
  }

  func completeFunction(callID: String, output: String) async {
    guard openCalls.remove(callID) != nil else { return }
    await connection?.sendControlIfPossible(.functionOutput(callID: callID, output: output), named: "rhobear_omni.function_output")
  }

  func closeDelegation(callID: String, reason: VoiceDelegationCloseReason) async {
    await completeFunction(callID: callID, output: RhoOmniChats.failure("The request was dropped: \(reason.rawValue)."))
  }

  /// A chat Rho wrote into has answered.
  func chatAnswered(chat: String, title: String, text: String) async {
    guard !finished else { return }
    await connection?.sendControlIfPossible(.chatAnswered(chat: chat, title: title, text: text), named: "rhobear_omni.chat_answered")
  }

  func setMuted(_ muted: Bool) async {
    isMuted = muted
    await audio?.setMuted(muted)
  }

  func finish(error: (any Error)?) async {
    guard !finished else { return }
    finished = true
    await finishLifecycle(error: error)
    await leave()
  }

  /// The room is left first; then the account's one call is free again.
  private func leave() async {
    guard let id = voiceSessionID, let rhobear else { return }
    voiceSessionID = nil
    // A cancelled call must still hang up.
    await Task.detached { await rhobear.endSession(id) }.value
  }
}
