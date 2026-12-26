// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
@preconcurrency import AVFoundation
import Foundation
import LiveKit

/// One call with Rho through LiveKit's own SDK (Apache 2.0), which does the
/// network. The microphone, the speaker and echo stay with the app's own
/// engine, as on every other voice: LiveKit runs without a sound device, takes
/// the engine's microphone and hands Rho's voice over. Rho is the room's one
/// agent; his words come as text streams and he asks for the person's chats by
/// RPC. Nobody else in the room is answered.
nonisolated final class RhoOmniRoom: NSObject, @unchecked Sendable {
  nonisolated private struct State {
    var answers: [String: CheckedContinuation<String, Never>] = [:]
    var closed = false
  }

  let events: AsyncThrowingStream<RhoOmniServerEvent, any Error>
  private let continuation: AsyncThrowingStream<RhoOmniServerEvent, any Error>.Continuation
  private let room: Room
  private let state = LiveRTCLocked(State())
  private let speaker: RhoOmniSpeaker

  private override init() {
    let (events, continuation) = AsyncThrowingStream<RhoOmniServerEvent, any Error>.makeStream()
    self.events = events
    self.continuation = continuation
    speaker = RhoOmniSpeaker { continuation.yield(.outputAudio($0)) }
    // The app's voice processing has cleaned the microphone already; twice distorts speech.
    room = Room(roomOptions: RoomOptions(defaultAudioCaptureOptions: .noProcessing))
    super.init()
    room.add(delegate: self)
  }

  static func join(_ session: RhoVoiceSession) async throws -> RhoOmniConnection {
    let call = RhoOmniRoom()
    do {
      try await call.open(session)
    } catch {
      await call.close()
      try Task.checkCancellation()
      throw RealtimeClientError.closed(VoiceCallUserMessage.networkStartFallback)
    }
    return RhoOmniConnection(
      events: call.events,
      send: { await call.send($0) },
      close: { await call.close() }
    )
  }

  private var rho: RemoteParticipant? {
    room.remoteParticipants.values.first { $0.kind == .agent }
  }

  private func open(_ session: RhoVoiceSession) async throws {
    // All of it before connecting: Rho speaks and may ask at once.
    for method in RhoOmniChats.methods {
      try await room.registerRpcMethod("rhobear.\(method)") { [weak self] call in
        await self?.answer(method, id: call.requestId, from: call.callerIdentity, payload: call.payload)
          ?? RhoOmniChats.failure("The call is over.")
      }
    }
    try await room.registerTextStreamHandler(for: "lk.transcription") { [weak self] reader, from in
      try await self?.hear(reader, from: from)
    }
    try AudioManager.shared.setManualRenderingMode(true)
    try await room.connect(url: session.url, token: session.token)
    _ = try await room.localParticipant.setMicrophone(enabled: true)
  }

  /// A reason goes back as `{"error": "a sentence"}`: Rho counts that as
  /// failed and says it. The SDK sends no words of ours with a thrown error.
  private func answer(_ method: String, id: String, from: Participant.Identity, payload: String) async -> String {
    guard from == rho?.identity else { return RhoOmniChats.failure("Only Rho may ask.") }
    let limit = Task { [weak self] in
      try? await Task.sleep(for: .seconds(RhoOmniChats.answerSeconds))
      if !Task.isCancelled { self?.settle(id, RhoOmniChats.failure("The computer has not answered yet. It may still get done.")) }
    }
    defer { limit.cancel() }
    return await withCheckedContinuation { waiting in
      let isOver = state.withLock { state -> Bool in
        if !state.closed { state.answers[id] = waiting }
        return state.closed
      }
      if isOver {
        waiting.resume(returning: RhoOmniChats.failure("The call is over."))
      } else {
        continuation.yield(.functionCall(callID: id, name: method, arguments: RhoOmniChats.parse(payload) ?? .object([:])))
      }
    }
  }

  private func settle(_ id: String, _ output: String) {
    state.withLock { $0.answers.removeValue(forKey: id) }?.resume(returning: output)
  }

  /// One stream is one stretch of words: the person's come whole each time, Rho's grow.
  private func hear(_ reader: TextStreamReader, from: Participant.Identity) async throws {
    let id = reader.info.attributes["lk.segment_id"] ?? reader.info.id
    if from == room.localParticipant.identity {
      let text = try await reader.readAll()
      // Read again: the end of a stream may bring what its start left out.
      let isFinal = reader.info.attributes["lk.transcription_final"] == "true"
      continuation.yield(.inputTranscript(utteranceID: id, text: text, final: isFinal))
    } else if from == rho?.identity {
      // Cut off or not, what he was saying is over.
      defer { continuation.yield(.responseDone(responseID: id)) }
      for try await words in reader where !words.isEmpty {
        continuation.yield(.outputTranscriptDelta(responseID: id, delta: words))
      }
    }
  }

  private func send(_ command: RhoOmniCommand) async {
    switch command {
    case let .appendAudio(pcm):
      if let buffer = PCM.playbackBuffer(from: pcm) { AudioManager.shared.mixer.capture(appAudio: buffer) }
    case let .functionOutput(callID, output):
      settle(callID, output)
    case let .chatAnswered(chat, title, text):
      guard let to = rho?.identity else { return }
      // An older Rho doesn't know the method: the answer is on the screen all the same.
      do {
        _ = try await room.localParticipant.performRpc(
          destinationIdentity: to, method: "rhobear.chats.answered",
          payload: RhoOmniChats.answered(chat: chat, title: title, text: text)
        )
      } catch {
        AppLog.voice.notice("Rho did not take a chat's answer")
      }
    }
  }

  private func close() async {
    let waiting = state.withLock { state -> [CheckedContinuation<String, Never>]? in
      guard !state.closed else { return nil }
      state.closed = true
      defer { state.answers.removeAll() }
      return Array(state.answers.values)
    }
    guard let waiting else { return }
    for answer in waiting { answer.resume(returning: RhoOmniChats.failure("The call is over.")) }
    await room.disconnect()
    continuation.finish()
  }
}

nonisolated extension RhoOmniRoom: RoomDelegate {
  func room(_ room: Room, participant: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication) {
    guard participant.kind == .agent, let voice = publication.track as? RemoteAudioTrack else { return }
    voice.add(audioRenderer: speaker)
  }

  func room(_ room: Room, participant: Participant, didUpdateConnectionQuality quality: ConnectionQuality) {
    guard participant is LocalParticipant else { return }
    continuation.yield(.linkQuality(poor: quality == .poor || quality == .lost))
  }

  func room(_ room: Room, didStartReconnectWithMode reconnectMode: ReconnectMode) {
    continuation.yield(.linkQuality(poor: true))
  }

  func room(_ room: Room, didCompleteReconnectWithMode reconnectMode: ReconnectMode) {
    continuation.yield(.linkQuality(poor: false))
  }

  func room(_ room: Room, didDisconnectWithError error: LiveKitError?) {
    guard !state.withLock({ $0.closed }) else { return }
    // Rho or our side ended it: the call is over, not lost.
    let isOver = switch error?.type {
    case nil, .cancelled, .roomDeleted, .participantRemoved, .duplicateIdentity: true
    default: false
    }
    continuation.yield(.closed(reason: error.map { "\($0.type)" } ?? "left", recoverable: !isOver))
  }
}

/// Rho's voice as the app's engine plays it: PCM16 24 kHz mono.
nonisolated private final class RhoOmniSpeaker: NSObject, AudioRenderer, @unchecked Sendable {
  private let play: @Sendable (Data) -> Void
  /// Touched only on the room's one sound thread.
  private var converter: AVAudioConverter?

  init(play: @escaping @Sendable (Data) -> Void) {
    self.play = play
  }

  func render(pcmBuffer: AVAudioPCMBuffer) {
    if converter?.inputFormat != pcmBuffer.format {
      converter = AVAudioConverter(from: pcmBuffer.format, to: PCM.transportFormat)
    }
    let frames = Double(pcmBuffer.frameLength) * PCM.sampleRate / pcmBuffer.format.sampleRate
    guard let converter, frames > 0,
          let output = AVAudioPCMBuffer(pcmFormat: PCM.transportFormat, frameCapacity: AVAudioFrameCount(frames.rounded(.up)) + 32)
    else { return }
    nonisolated(unsafe) var input: AVAudioPCMBuffer? = pcmBuffer
    converter.convert(to: output, error: nil) { _, status in
      // “No data now” rather than the end: the next buffer goes on from this one.
      status.pointee = input == nil ? .noDataNow : .haveData
      defer { input = nil }
      return input
    }
    guard output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return }
    play(Data(bytes: samples, count: Int(output.frameLength) * 2))
  }
}
