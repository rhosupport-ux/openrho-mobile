import ComposableArchitecture
import Foundation

/// Ending a call: the caption log's append-and-trim, and `finish`, the one
/// exit every call-stop path takes.
extension VoiceFeature {
  /// Keeps the newest `VoiceTranscriptRecord.maxLogLines`, all a session's
  /// log keeps at hang-up; the line updated is almost always the newest.
  func upsertCaption(_ state: inout State, id: String, role: VoiceTranscriptTail.Role, text: String) {
    if let index = state.captions.lastIndex(where: { $0.id == id }) {
      state.captions[index].text = text
    } else {
      state.captions.append(State.Caption(id: id, role: role, text: text))
      if state.captions.count > VoiceTranscriptRecord.maxLogLines {
        state.captions.removeFirst(state.captions.count - VoiceTranscriptRecord.maxLogLines)
      }
    }
  }

  /// One exit for every way a call stops: persist once, drop in-flight work
  /// and timers, and tell the host only when the call is actually over.
  /// Dropped work is abandoned, not interrupted: the session keeps running.
  func finish(_ state: inout State, phase: State.Phase) -> Effect<Action> {
    let inFlightCallIDs = state.pendingWork.map(\.callID)
      + state.abandonedCallIDs
      + state.delegatorWork
      + state.sessionDelegator.inFlightCallIDs
    let watchEffects = state.replyWatch.step(.callPhaseChanged(.ended))
    state.delegatorWork = []
    for capture in state.sessionDelegator.resetForCallEnd() {
      state.tail.release(capture)
    }
    state.persistTranscript(endedAt: now)
    state.isAssistantSpeaking = false
    state.isReconnecting = false
    state.isAudioInterrupted = false
    state.clearLiveReply()
    state.pendingWork = []
    state.besides = []
    state.heldContent = []
    state.abandonedCallIDs = []
    state.phase = phase
    // The kind only: a failure's message can carry the service's own text.
    let ended = switch phase {
    case .failed: "failed"
    case .dropped: "dropped"
    default: "ended"
    }
    AppLog.voice.notice("Call \(ended)")
    let cancel: Effect<Action> = .merge(
      .cancel(id: CancelID.call),
      .cancel(id: CancelID.goodbye),
      .cancel(id: CancelID.callScope),
      .merge(inFlightCallIDs.map { .cancel(id: CancelID.workAdmission($0)) }),
      .merge(inFlightCallIDs.map { .cancel(id: CancelID.workCall($0)) }),
      .cancel(id: CancelID.reconnecting),
      .cancel(id: CancelID.instructions),
      .cancel(id: CancelID.replyActiveRefresh),
      runReplyWatch(watchEffects, state: state)
    )
    // Refused in this pass, so the reply leaves before the socket closes.
    let screenRequest = VoiceScreenRequestFeature().endCall(&state.screenRequest).map(Action.screenRequest)
    let openLink = VoiceOpenLinkFeature().endCall(&state.openLink).map(Action.openLink)
    let callAudio = VoiceCallAudioFeature().endCall(&state.callAudio).map(Action.callAudio)
    state.floatingStage.isHeld = false
    return phase == .ended
      ? .merge(cancel, screenRequest, openLink, callAudio, .send(.delegate(.ended)))
      : .merge(cancel, screenRequest, openLink, callAudio)
  }
}
