// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
// Coordinator contract: docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md §4–§6.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.dependency
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow

/**
 * rhobear-omni: the engine's server owns turns (its turn controller), the
 * brain and TTS, so there is no `response.create` here — replies arrive on
 * their own, barge-in is `response.interrupt`, and tool results ride
 * `function.output`. Socket rotation, reconnect and the audio lifecycle come
 * from [VoiceSessionCoordinator], the same base the other engines use.
 *
 * Deliberate adaptations at the seam (`docs/parity/voice.md`):
 * - `user.transcript` emits non-final deltas and full final text through [VoiceCallEvent.UserTranscript].
 * - `function.progress` has no seam event; it is logged.
 * - A result whose call belonged to an earlier session goes out as
 *   `instructions.append` context (omni has no system-message command).
 * - `retarget` carries the current brain and coding-session target into commands and reconnection.
 */
class RhoOmniCallCoordinator(
    timing: VoiceCallTiming = VoiceCallTiming.live,
    diagnostics: VoiceCallDiagnostics = dependency(VoiceCallDiagnostics),
    /** The actor's single lane; tests pass their virtual-time dispatcher. */
    dispatcher: CoroutineDispatcher = Dispatchers.Default.limitedParallelism(1),
) : VoiceSessionCoordinator<RhoOmniServerEvent, RhoOmniCommand, Nothing>(timing, diagnostics, dispatcher) {
    override val defaultSessionLimit = 60.0 * 60
    override val defaultDiagnosticDomain = "rhobear_omni"
    override val expiredDiagnosticDomain = "rhobear_omni_expired"
    override val canSwapToStandby get() = floor.floorIsFree && openCalls.isEmpty()

    private var config: RealtimeSessionConfig? = null
    private var omni: RhoOmniClient? = null
    private var catalog: RhoVoiceCatalogClient? = null
    private var account: RhoAccountClient? = null
    private var voiceSessionID: String? = null
    private var catalogExpiresAt: java.time.Instant? = null
    /** A recoverable close resumes this voice session instead of starting anew. */
    private var resumableVoiceSessionID: String? = null
    private var currentResponseID: String? = null
    private var cancelledResponseID: String? = null
    private var floor = VoiceTurnTaking(hasSession = false)
    private val openCalls = mutableSetOf<String>()
    private val orphanCalls = mutableSetOf<String>()
    private val lastPartial = mutableMapOf<String, Pair<Int, String>>()
    private val assistantText = mutableMapOf<String, StringBuilder>()

    suspend fun start(
        config: RealtimeSessionConfig,
        omni: RhoOmniClient,
        catalog: RhoVoiceCatalogClient,
        account: RhoAccountClient,
        audio: VoiceAudioClient,
    ): Flow<VoiceCallEvent> = serialized {
        this.config = config; this.omni = omni; this.catalog = catalog; this.account = account
        startAudioAndSocket(config.isAtEar, audio)
    }

    override suspend fun completeFunctionImpl(callID: String, output: String) {
        val orphaned = orphanCalls.remove(callID)
        val wasOpen = openCalls.remove(callID)
        val socket = active
        if (orphaned || socket?.ready != true) {
            if (orphaned || wasOpen) {
                sendControlIfPossible(
                    RhoOmniCommand.AppendInstructions("Result of an earlier request, made before the call moved to this connection:\n$output"),
                    "rhobear_omni.orphaned_output",
                )
            }
            return
        }
        // A call ID the engine never opened is never acknowledged.
        if (!wasOpen) {
            voiceLog.debug("Omni function output for an unknown call dropped")
            return
        }
        socket.connection.sendControl(RhoOmniCommand.FunctionOutput(callID, output), "rhobear_omni.function_output")
    }

    override suspend fun closeDelegationImpl(callID: String, reason: VoiceDelegationCloseReason) {
        val wasOpen = openCalls.remove(callID)
        val wasOrphan = orphanCalls.remove(callID)
        val socket = active
        if (wasOpen && socket != null && socket.ready) {
            socket.connection.sendControlIfPossible(
                RhoOmniCommand.FunctionOutput(callID, "{\"status\":\"${reason.rawValue}\"}"),
                "rhobear_omni.function_output",
            )
        }
        if (wasOpen || wasOrphan) discardStandbyAndRescheduleRotation()
    }

    override suspend fun setMutedImpl(muted: Boolean) {
        audio?.setMuted?.invoke(muted)
        control(
            if (muted) RhoOmniCommand.MuteInput else RhoOmniCommand.UnmuteInput,
            if (muted) "rhobear_omni.input_audio_mute" else "rhobear_omni.input_audio_unmute",
        )
        if (!finished && muted && floor.userSpeaking) {
            floor = floor.userStoppedSpeaking().first
            control(RhoOmniCommand.CommitAudio, "rhobear_omni.commit_audio")
        }
    }

    override suspend fun updateInstructions(full: String, delta: String?) = serialized {
        if (finished) return@serialized
        val updated = config?.copy(instructions = full) ?: return@serialized
        config = updated
        control(RhoOmniCommand.SessionUpdate(full), "rhobear_omni.session_update")
        delta?.let { control(RhoOmniCommand.AppendInstructions(it), "rhobear_omni.instructions_append") }
        Unit
    }

    suspend fun retarget(target: RhoOmniOptions) = serialized {
        if (finished) return@serialized
        config = config?.copy(omni = target)
        // Before the first suspension: a prepared standby still carries the
        // previous target, and promoting it (a loss while the command below is
        // sending) would silently move the call back to the session it just
        // left. Drop it and let the rotation prepare one on the new target; a
        // socket still negotiating (standby, reconnect or first open) is
        // discarded by the epoch check when it returns.
        lifecycle.configEpoch += 1
        discardStandbyAndRescheduleRotation()
        retargetImpl()
    }

    override suspend fun retargetImpl() {
        val omni = config?.omni ?: return
        // A null target is the supported detach: the brain returns to the
        // plain conversation when the call moved onto a draft.
        control(RhoOmniCommand.Retarget(brain = omni.brain, targetSessionID = omni.targetSessionID), "rhobear_omni.session_retarget")
    }

    override suspend fun open(seeded: Boolean): VoiceCallSocket<RhoOmniServerEvent, RhoOmniCommand, Nothing> {
        val client = omni ?: throw RealtimeClientError.Closed("The voice connection is closed.")
        val catalog = catalog ?: throw RealtimeClientError.Closed("The voice connection is closed.")
        val account = account ?: throw RealtimeClientError.Closed("The voice connection is closed.")
        val config = config ?: throw RealtimeClientError.Closed("The voice connection is closed.")
        val server = config.serverVoice ?: throw RhoVoiceError.InvalidServerURL
        return openSocket(seeded, {
            // §12: an explicit denial blocks before a socket opens; unknown
            // proceeds, and the server's own answer remains the final word.
            val entitlement = account.entitlement(server)
            if (entitlement != null && !entitlement.allowed) throw RhoVoiceError.EntitlementBlocked(entitlement)
            val request = RhoVoiceSessionRequest(model = config.model.ifBlank { null }, voice = config.omni?.voice)
            val resumable = if (seeded) resumableVoiceSessionID else null
            val session = if (resumable != null) {
                val resumed = try {
                    catalog.resumeSession(server, resumable)
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    null
                }
                resumed ?: catalog.createSession(server, request)
            } else {
                catalog.createSession(server, request)
            }
            resumableVoiceSessionID = null
            voiceSessionID = session.voiceSessionID
            catalogExpiresAt = session.expiresAt
            client.connect(session.transport, omniConfig(config))
        })
    }

    private fun omniConfig(config: RealtimeSessionConfig): RhoOmniSessionConfig = RhoOmniSessionConfig(
        brain = config.omni?.brain ?: RhoOmniBrain.conversation,
        targetSessionID = config.omni?.targetSessionID,
        model = config.model.ifBlank { null },
        voice = config.omni?.voice,
        instructions = config.instructions,
        tools = config.tools,
    )

    override suspend fun activate(socket: VoiceCallSocket<RhoOmniServerEvent, RhoOmniCommand, Nothing>) {
        val previous = active
        active = socket
        if (standby?.id == socket.id) standby = null
        retireSessionState()
        activateAudio(socket)
        if (previous != null && previous.id != socket.id) discard(previous)
        if (!finished && socket.ready && active?.id == socket.id) attached(socket)
    }

    override fun retireSessionState() {
        orphanCalls += openCalls; openCalls.clear()
        currentResponseID = null; cancelledResponseID = null
        lastPartial.clear(); assistantText.clear()
        floor = floor.sessionChanged()
    }

    private suspend fun attached(socket: VoiceCallSocket<RhoOmniServerEvent, RhoOmniCommand, Nothing>) {
        noteSocketAttached()
        active?.attached = true
        floor = floor.sessionConfirmed().first
        scheduleRotation(socket)
    }

    override suspend fun forwardCapture(chunk: ByteArray) {
        if (finished) return
        uplinkSendStarted()
        try { connection?.send?.invoke(RhoOmniCommand.AppendAudio(chunk)) }
        catch (error: CancellationException) { throw error }
        catch (_: Exception) { /* Audio chunks are best effort, never per-frame logged. */ }
        finally { uplinkSendFinished() }
    }

    private suspend fun control(command: RhoOmniCommand, name: String) {
        if (!finished) connection?.sendControlIfPossible(command, name)
    }

    private suspend fun sendControlIfPossible(command: RhoOmniCommand, name: String): Boolean =
        if (finished) false else connection?.sendControlIfPossible(command, name) ?: false

    override suspend fun handle(event: RhoOmniServerEvent, socket: Int) {
        if (standby?.id == socket) {
            if (event is RhoOmniServerEvent.SessionStarted) {
                standby?.ready = true; standby?.expiresAt = event.expiresAt ?: catalogExpiresAt; swapToStandby()
            }
            return
        }
        if (finished || active?.id != socket) return
        when (event) {
            is RhoOmniServerEvent.SessionStarted -> {
                noteSessionConfirmed(event.expiresAt ?: catalogExpiresAt)
                active?.let { attached(it) }
                setLinkPoor(false)
            }
            RhoOmniServerEvent.Ignored -> Unit
            RhoOmniServerEvent.SpeechStarted -> {
                val interrupting = currentResponseID
                val (next, _) = floor.userStartedSpeaking(); floor = next
                val played = audio?.flush?.invoke() ?: 0
                voiceLog.info("Omni speech started; interrupting ${interrupting != null}, heard $played ms")
                if (interrupting != null) {
                    cancelledResponseID = interrupting
                    currentResponseID = null
                    control(RhoOmniCommand.InterruptResponse(interrupting, played), "rhobear_omni.response_interrupt")
                }
                emit(VoiceCallEvent.UserSpeechStarted)
            }
            is RhoOmniServerEvent.SpeechStopped -> {
                floor = floor.userStoppedSpeaking().first
                swapToStandby()
            }
            is RhoOmniServerEvent.InputTranscript -> {
                val previous = lastPartial[event.utteranceID]
                if (previous != null && event.revision <= previous.first) return
                val text = if (event.final) {
                    event.text
                } else {
                    val before = previous?.second.orEmpty()
                    if (event.text.startsWith(before)) event.text.drop(before.length) else event.text
                }
                if (event.final) lastPartial.remove(event.utteranceID) else lastPartial[event.utteranceID] = event.revision to event.text
                emit(VoiceCallEvent.UserTranscript(event.utteranceID, text, event.final))
            }
            is RhoOmniServerEvent.ResponseStarted -> {
                currentResponseID = event.responseID
                assistantText[event.responseID] = StringBuilder()
                val (next, cancel) = floor.responseCreated(); floor = next
                if (cancel && floor.userSpeaking) {
                    // Began after the user's first word: it goes, the floor stays theirs.
                    cancelledResponseID = event.responseID
                    currentResponseID = null
                    control(RhoOmniCommand.InterruptResponse(event.responseID, 0), "rhobear_omni.response_interrupt")
                }
            }
            is RhoOmniServerEvent.OutputTranscriptDelta -> {
                assistantText.getOrPut(event.responseID) { StringBuilder() }.append(event.delta)
                emit(VoiceCallEvent.AssistantDelta(event.responseID, event.delta))
            }
            is RhoOmniServerEvent.OutputAudio -> {
                if (cancelledResponseID != null && event.responseID == cancelledResponseID) return
                if (floor.audioInterrupted) return
                if (event.pcm.size >= 2) floor = floor.audioEnqueued(event.responseID)
                audio?.enqueue?.invoke(event.pcm, event.responseID)
            }
            is RhoOmniServerEvent.ResponseDone -> {
                if (currentResponseID == event.responseID) currentResponseID = null
                if (cancelledResponseID == event.responseID) cancelledResponseID = null
                floor = floor.responseDone().first
                emit(VoiceCallEvent.AssistantDone(event.responseID, assistantText.remove(event.responseID)?.toString() ?: ""))
                swapToStandby()
            }
            is RhoOmniServerEvent.FunctionCall -> {
                openCalls += event.callID
                emit(VoiceCallEvent.FunctionCall(event.callID, event.name, event.arguments))
            }
            is RhoOmniServerEvent.FunctionProgress -> {
                voiceLog.debug("Omni function ${event.callID.takeLast(4)}: ${event.caption}")
            }
            is RhoOmniServerEvent.SessionWarning -> {
                voiceLog.notice("Omni session warning ${event.code}: ${event.message}")
            }
            is RhoOmniServerEvent.SessionClosed -> {
                if (event.recoverable) {
                    resumableVoiceSessionID = voiceSessionID
                    socketLost(socket, VoiceSessionLoss.Expired(event.reason))
                } else {
                    emit(VoiceCallEvent.ServiceError("The omni voice session ended: ${event.reason}"))
                    finish(RealtimeClientError.Closed("The omni voice session ended: ${event.reason}"))
                }
            }
            is RhoOmniServerEvent.Error -> {
                val disposition = RealtimeServerError.Disposition.classify(type = null, code = event.code, message = event.message)
                when {
                    disposition == RealtimeServerError.Disposition.sessionExpired -> {
                        resumableVoiceSessionID = voiceSessionID
                        socketLost(socket, VoiceSessionLoss.Expired(event.code ?: event.message, event.message))
                    }
                    event.retryable -> voiceLog.debug("Omni retryable error ${event.code ?: "no code"}: ${event.message}")
                    else -> {
                        emit(VoiceCallEvent.ServiceError(event.message))
                        finish(RealtimeClientError.Closed(event.message))
                    }
                }
            }
        }
    }

    override suspend fun handleAudio(event: VoiceAudioEvent) {
        when (event) {
            VoiceAudioEvent.playbackDrained -> {
                emit(VoiceCallEvent.AssistantPlaybackFinished)
                floor = floor.playbackDrained().first
                swapToStandby()
            }
            VoiceAudioEvent.interrupted -> { floor = floor.audioWasInterrupted(); emit(VoiceCallEvent.AudioInterrupted) }
            VoiceAudioEvent.resumed -> { floor = floor.audioResumed().first; emit(VoiceCallEvent.AudioResumed) }
            VoiceAudioEvent.routeChanged -> emit(VoiceCallEvent.RouteChanged)
            VoiceAudioEvent.mediaServicesReset -> {
                emit(VoiceCallEvent.ServiceError("Audio was reset by the system. Start the call again."))
                finish(null)
            }
        }
    }

    override fun finishing() {
        lastPartial.clear(); assistantText.clear()
    }
}
