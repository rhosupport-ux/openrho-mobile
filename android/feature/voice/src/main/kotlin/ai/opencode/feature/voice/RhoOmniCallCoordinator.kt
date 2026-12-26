// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.dependency
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.withContext

/**
 * RHOBEAR Omni: Rho's side owns turns, cut-in, the thinking and the voice, and the room owns the
 * sound and the network. So there is nothing to rotate, forward or cancel here: this turns what the
 * room says into the call's events, and joins the same call again when the line is really gone.
 */
class RhoOmniCallCoordinator(
    timing: VoiceCallTiming = VoiceCallTiming.live,
    diagnostics: VoiceCallDiagnostics = dependency(VoiceCallDiagnostics),
    /** The actor's single lane; tests pass their virtual-time dispatcher. */
    dispatcher: CoroutineDispatcher = Dispatchers.Default.limitedParallelism(1),
) : VoiceSessionCoordinator<RhoOmniServerEvent, RhoOmniCommand, Nothing>(timing, diagnostics, dispatcher) {
    /** No call ends by the clock: only a hang-up, a line that is really gone, or used-up credit. */
    override val defaultSessionLimit = Double.POSITIVE_INFINITY
    override val defaultDiagnosticDomain = "rhobear_omni"
    override val expiredDiagnosticDomain = "rhobear_omni_expired"
    /** One call per account: a second room beside the first would end it. */
    override val canSwapToStandby get() = false

    private var config: RealtimeSessionConfig? = null
    private var omni: RhoOmniClient? = null
    private var catalog: RhoVoiceCatalogClient? = null
    private var voiceSessionID: String? = null
    private val openCalls = mutableSetOf<String>()
    /** The person's utterances already begun, so each one interrupts once. */
    private var utterance: String? = null
    private val partial = mutableMapOf<String, String>()
    private val said = mutableMapOf<String, StringBuilder>()

    suspend fun start(config: RealtimeSessionConfig, omni: RhoOmniClient, catalog: RhoVoiceCatalogClient, audio: VoiceAudioClient): Flow<VoiceCallEvent> = serialized {
        this.config = config; this.omni = omni; this.catalog = catalog
        startAudioAndSocket(config.isAtEar, audio)
    }

    override suspend fun open(seeded: Boolean): VoiceCallSocket<RhoOmniServerEvent, RhoOmniCommand, Nothing> {
        val client = omni ?: throw RealtimeClientError.Closed("The voice connection is closed.")
        val catalog = catalog ?: throw RealtimeClientError.Closed("The voice connection is closed.")
        val config = config ?: throw RealtimeClientError.Closed("The voice connection is closed.")
        return openSocket(seeded, {
            val before = voiceSessionID.takeIf { seeded }
            val session = if (before != null) {
                try {
                    catalog.resumeSession(before)
                } catch (error: RhoVoiceError.Rejected) {
                    // It ended while this phone was away: over, not broken.
                    if (error.isOver) finish(null)
                    throw error
                }
            } else {
                catalog.createSession(RhoVoiceSessionRequest(model = config.model.ifBlank { null }, voice = config.omni?.voice, tools = RhoOmniChats.methods))
            }
            voiceSessionID = session.id
            client.connect(session)
        })
    }

    override suspend fun activate(socket: VoiceCallSocket<RhoOmniServerEvent, RhoOmniCommand, Nothing>) {
        active = socket
        retireSessionState()
        activateAudio(socket)
    }

    override fun retireSessionState() { openCalls.clear(); utterance = null; partial.clear(); said.clear() }

    override suspend fun completeFunctionImpl(callID: String, output: String) {
        if (!openCalls.remove(callID)) return
        connection?.sendControlIfPossible(RhoOmniCommand.FunctionOutput(callID, output), "rhobear_omni.function_output")
    }

    override suspend fun closeDelegationImpl(callID: String, reason: VoiceDelegationCloseReason) {
        if (!openCalls.remove(callID)) return
        connection?.sendControlIfPossible(RhoOmniCommand.FunctionOutput(callID, RhoOmniChats.failure("The request was dropped: ${reason.rawValue}.")), "rhobear_omni.function_output")
    }

    /** A chat Rho wrote into has answered. */
    suspend fun chatAnswered(chat: String, title: String, text: String) = serialized {
        if (!finished) connection?.sendControlIfPossible(RhoOmniCommand.ChatAnswered(chat, title, text), "rhobear_omni.chat_answered")
        Unit
    }

    override suspend fun setMutedImpl(muted: Boolean) {
        audio?.setMuted?.invoke(muted)
        connection?.sendControlIfPossible(if (muted) RhoOmniCommand.MuteInput else RhoOmniCommand.UnmuteInput, "rhobear_omni.mute")
    }

    /** Rho's instructions are his own; which chat is on screen he reads from the chat list. */
    override suspend fun updateInstructions(full: String, delta: String?) = Unit

    /** The room carries the microphone itself. */
    override suspend fun forwardCapture(chunk: ByteArray) = Unit

    override suspend fun handle(event: RhoOmniServerEvent, socket: Int) {
        if (finished || active?.id != socket) return
        when (event) {
            RhoOmniServerEvent.SessionStarted -> {
                // The token's own minute is not the call's: no expiry, no rotation.
                noteSessionConfirmed(null)
                noteSocketAttached(resetLinkQuality = true)
                active?.attached = true
            }
            is RhoOmniServerEvent.InputTranscript -> {
                if (utterance != event.utteranceID) { utterance = event.utteranceID; emit(VoiceCallEvent.UserSpeechStarted) }
                val before = partial[event.utteranceID].orEmpty()
                if (event.final) {
                    partial.remove(event.utteranceID)
                    emit(VoiceCallEvent.UserTranscript(event.utteranceID, event.text, true))
                } else {
                    partial[event.utteranceID] = event.text
                    val news = if (event.text.startsWith(before)) event.text.drop(before.length) else event.text
                    if (news.isNotEmpty()) emit(VoiceCallEvent.UserTranscript(event.utteranceID, news, false))
                }
            }
            is RhoOmniServerEvent.OutputTranscriptDelta -> {
                said.getOrPut(event.responseID) { StringBuilder() }.append(event.delta)
                emit(VoiceCallEvent.AssistantDelta(event.responseID, event.delta))
            }
            is RhoOmniServerEvent.ResponseDone -> emit(VoiceCallEvent.AssistantDone(event.responseID, said.remove(event.responseID)?.toString().orEmpty()))
            is RhoOmniServerEvent.FunctionCall -> {
                openCalls += event.callID
                emit(VoiceCallEvent.FunctionCall(event.callID, event.name, event.arguments))
            }
            is RhoOmniServerEvent.LinkQuality -> setLinkPoor(event.poor)
            is RhoOmniServerEvent.SessionClosed -> {
                voiceLog.notice("Omni room closed: ${event.reason}")
                // Rho said why before he hung up: the call is over, not broken.
                if (event.recoverable) socketLost(socket, VoiceSessionLoss.Expired(event.reason)) else finish(null)
            }
        }
    }

    override suspend fun handleAudio(event: VoiceAudioEvent) {
        when (event) {
            VoiceAudioEvent.playbackDrained -> emit(VoiceCallEvent.AssistantPlaybackFinished)
            VoiceAudioEvent.interrupted -> emit(VoiceCallEvent.AudioInterrupted)
            VoiceAudioEvent.resumed -> emit(VoiceCallEvent.AudioResumed)
            VoiceAudioEvent.routeChanged -> emit(VoiceCallEvent.RouteChanged)
            VoiceAudioEvent.mediaServicesReset -> {
                emit(VoiceCallEvent.ServiceError("Audio was reset by the system. Start the call again."))
                finish(null)
            }
        }
    }

    override suspend fun end() {
        super.end()
        val id = voiceSessionID ?: return
        voiceSessionID = null
        withContext(NonCancellable) { catalog?.endSession?.invoke(id) }
    }
}
