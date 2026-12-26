// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

// rhobear-omni: RHOBEAR's own voice. The sound runs through a LiveKit room (RhoOmniRoom); these are
// the words between that room and the call, free of LiveKit so the call is tested without it.

/** The omni part of [RealtimeSessionConfig], filled by `VoiceRoute.sessionConfig`. */
data class RhoOmniOptions(val voice: String? = null)

/** What the call asks of the room. Turns and barge-in are decided on Rho's side. */
sealed interface RhoOmniCommand {
    data object MuteInput : RhoOmniCommand
    data object UnmuteInput : RhoOmniCommand

    /** The answer to a [RhoOmniServerEvent.FunctionCall], or `{"error": …}`. */
    data class FunctionOutput(val callID: String, val output: String) : RhoOmniCommand

    /** A chat Rho wrote into has answered: he says it when nobody is speaking. */
    data class ChatAnswered(val chat: String, val title: String, val text: String) : RhoOmniCommand
}

sealed interface RhoOmniServerEvent {
    /** The room is open. */
    data object SessionStarted : RhoOmniServerEvent

    /** The person's words so far; [text] is the whole utterance. */
    data class InputTranscript(val utteranceID: String, val text: String, val final: Boolean) : RhoOmniServerEvent

    data class OutputTranscriptDelta(val responseID: String, val delta: String) : RhoOmniServerEvent

    data class ResponseDone(val responseID: String) : RhoOmniServerEvent

    /** Rho asks for one of [RhoOmniChats.methods]. */
    data class FunctionCall(val callID: String, val name: String, val arguments: RealtimeJSON) : RhoOmniServerEvent

    data class LinkQuality(val poor: Boolean) : RhoOmniServerEvent

    /** [recoverable]: the line is gone, the call isn't; it is joined again by its ID. */
    data class SessionClosed(val reason: String, val recoverable: Boolean) : RhoOmniServerEvent
}
