// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
// Wire contract: docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md §4.
package ai.opencode.feature.voice

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.Instant

// rhobear-omni: the RHOBEAR omni voice engine, reached through a paired
// server's `/v1/voice/` routes. Kept free of audio and server knowledge so
// it can be tested from fixtures, like RealtimeProtocol.

/** What the omni session's brain reasons over (§6 brain router). */
@Serializable
enum class RhoOmniBrain(val rawValue: String) {
    /** A plain conversation; no OpenRho session context. */
    @SerialName("conversation") conversation("conversation"),

    /** The brain reads and delegates into an OpenRho session on the server. */
    @SerialName("openrho-session") openrhoSession("openrho-session");
}

/**
 * One `session.start`: the brain, optional catalog-chosen model and voice
 * identifiers (never hard-coded here), instructions and tools. Audio is
 * PCM16 mono at 24 kHz in both directions (§6 STT/TTS stages).
 */
data class RhoOmniSessionConfig(
    val brain: RhoOmniBrain = RhoOmniBrain.conversation,
    /** The OpenRho session the brain answers from, for `openrhoSession`. */
    val targetSessionID: String? = null,
    /** A model id from `GET /v1/voice/models`; null lets the server choose. */
    val model: String? = null,
    /** A voice id from `GET /v1/voice/voices`; null lets the server choose. */
    val voice: String? = null,
    val instructions: String,
    val tools: List<RealtimeFunctionTool> = emptyList(),
    val sampleRate: Int = 24_000,
)

/** The omni part of [RealtimeSessionConfig], filled by `VoiceRoute.sessionConfig`. */
data class RhoOmniOptions(
    val brain: RhoOmniBrain = RhoOmniBrain.conversation,
    val targetSessionID: String? = null,
    val voice: String? = null,
)

sealed interface RhoOmniCommand {
    data class SessionStart(val config: RhoOmniSessionConfig) : RhoOmniCommand

    /** PCM16 mono 24 kHz. */
    class AppendAudio(val data: ByteArray) : RhoOmniCommand {
        override fun equals(other: Any?): Boolean = other is AppendAudio && other.data.contentEquals(data)
        override fun hashCode(): Int = data.contentHashCode()
        override fun toString(): String = "AppendAudio(${data.size} bytes)"
    }

    data object MuteInput : RhoOmniCommand
    data object UnmuteInput : RhoOmniCommand

    /** Ends the user's turn now (muting mid-sentence sends no more audio to detect it). */
    data object CommitAudio : RhoOmniCommand

    /** Barge-in: stop the response still speaking; `responseID` null means any. */
    data class InterruptResponse(val responseID: String?, val audibleDurationMs: Int) : RhoOmniCommand

    data class FunctionOutput(val callID: String, val output: String) : RhoOmniCommand

    /** Replaces the session's instructions. */
    data class SessionUpdate(val instructions: String) : RhoOmniCommand

    /** Adds context the brain reads but nobody said, e.g. a retarget delta. */
    data class AppendInstructions(val content: String) : RhoOmniCommand

    /** The call moved to another session, or onto no session at all: `brain`
     * carries what the brain now reasons over, and a null `targetSessionID`
     * detaches to the plain conversation. Nothing in flight is dropped. */
    data class Retarget(val brain: RhoOmniBrain, val targetSessionID: String?) : RhoOmniCommand

    data object CloseSession : RhoOmniCommand

    val json: RealtimeJSON
        get() = when (this) {
            is SessionStart -> {
                val body = linkedMapOf<String, RealtimeJSON>(
                    "type" to RealtimeJSONs.string("session.start"),
                    "engine" to RealtimeJSONs.string("rhobear-omni"),
                    "brain" to RealtimeJSONs.obj(
                        buildMap {
                            put("type", RealtimeJSONs.string(config.brain.rawValue))
                            config.targetSessionID?.let { put("targetSessionID", RealtimeJSONs.string(it)) }
                        },
                    ),
                    "transport" to RealtimeJSONs.string("websocket"),
                    "audio" to RealtimeJSONs.obj(
                        "input" to RealtimeJSONs.obj(
                            "type" to RealtimeJSONs.string("audio/pcm"),
                            "rate" to RealtimeJSONs.number(config.sampleRate),
                        ),
                        "output" to RealtimeJSONs.obj(
                            "type" to RealtimeJSONs.string("audio/pcm"),
                            "rate" to RealtimeJSONs.number(config.sampleRate),
                        ),
                    ),
                    "instructions" to RealtimeJSONs.string(config.instructions),
                    "tools" to RealtimeJSONs.array(config.tools.map { tool ->
                        RealtimeJSONs.obj(
                            "type" to RealtimeJSONs.string("function"),
                            "name" to RealtimeJSONs.string(tool.name),
                            "description" to RealtimeJSONs.string(tool.description),
                            "parameters" to tool.parameters,
                        )
                    }),
                )
                config.model?.let { body["model"] = RealtimeJSONs.string(it) }
                config.voice?.let { body["voice"] = RealtimeJSONs.string(it) }
                RealtimeJSONs.obj(body)
            }
            is AppendAudio -> RealtimeJSONs.obj(
                "type" to RealtimeJSONs.string("input_audio.append"),
                "audio" to RealtimeJSONs.string(data.base64Encoded()),
            )
            MuteInput -> RealtimeJSONs.obj("type" to RealtimeJSONs.string("input_audio.mute"))
            UnmuteInput -> RealtimeJSONs.obj("type" to RealtimeJSONs.string("input_audio.unmute"))
            CommitAudio -> RealtimeJSONs.obj("type" to RealtimeJSONs.string("input_audio.commit"))
            is InterruptResponse -> {
                val body = linkedMapOf<String, RealtimeJSON>(
                    "type" to RealtimeJSONs.string("response.interrupt"),
                    "audibleDurationMs" to RealtimeJSONs.number(audibleDurationMs),
                )
                responseID?.let { body["responseID"] = RealtimeJSONs.string(it) }
                RealtimeJSONs.obj(body)
            }
            is FunctionOutput -> RealtimeJSONs.obj(
                "type" to RealtimeJSONs.string("function.output"),
                "callID" to RealtimeJSONs.string(callID),
                "output" to RealtimeJSONs.string(output),
            )
            is SessionUpdate -> RealtimeJSONs.obj(
                "type" to RealtimeJSONs.string("session.update"),
                "instructions" to RealtimeJSONs.string(instructions),
            )
            is AppendInstructions -> RealtimeJSONs.obj(
                "type" to RealtimeJSONs.string("instructions.append"),
                "content" to RealtimeJSONs.string(content),
            )
            is Retarget -> {
                // The typed target mirrors `session.start`'s brain object: the
                // brain's type always rides, and a draft move omits the
                // session ID so the server detaches to the conversation.
                val target = linkedMapOf<String, RealtimeJSON>(
                    "brain" to RealtimeJSONs.string(brain.rawValue),
                )
                targetSessionID?.let { target["sessionID"] = RealtimeJSONs.string(it) }
                RealtimeJSONs.obj(
                    "type" to RealtimeJSONs.string("session.retarget"),
                    "target" to RealtimeJSONs.obj(target),
                )
            }
            CloseSession -> RealtimeJSONs.obj("type" to RealtimeJSONs.string("session.close"))
        }

    fun encoded(): ByteArray = json.encodedBytes()
}

/** Events from the omni engine (§4). Decoding never throws on unknown types. */
sealed interface RhoOmniServerEvent {
    data class SessionStarted(val sessionID: String, val voiceSessionID: String, val expiresAt: Instant?) : RhoOmniServerEvent
    data object SpeechStarted : RhoOmniServerEvent
    data class SpeechStopped(val utteranceID: String?) : RhoOmniServerEvent

    /**
     * Partial transcripts revise (`revision` grows); `final` settles the
     * utterance. `stability` is advisory and not surfaced above this layer.
     */
    data class InputTranscript(
        val utteranceID: String,
        val revision: Int,
        val text: String,
        val final: Boolean,
        val startMs: Int?,
        val endMs: Int?,
    ) : RhoOmniServerEvent

    data class ResponseStarted(val responseID: String) : RhoOmniServerEvent
    data class OutputTranscriptDelta(val responseID: String, val delta: String) : RhoOmniServerEvent

    class OutputAudio(val responseID: String, val sequence: Int, val pcm: ByteArray) : RhoOmniServerEvent {
        override fun equals(other: Any?): Boolean =
            other is OutputAudio && other.responseID == responseID && other.sequence == sequence && other.pcm.contentEquals(pcm)
        override fun hashCode(): Int = (responseID.hashCode() * 31 + sequence) * 31 + pcm.contentHashCode()
        override fun toString(): String = "OutputAudio(responseID=$responseID, sequence=$sequence, ${pcm.size} bytes)"
    }

    data class ResponseDone(val responseID: String, val finishReason: String, val audibleDurationMs: Int?) : RhoOmniServerEvent {
        /** `completed` means the answer wasn't cut off or failed. */
        val finishedWell: Boolean get() = finishReason == "completed"
    }

    /** The brain asks for a tool (§6.3 `delegate` shape rides this too). */
    data class FunctionCall(val callID: String, val responseID: String?, val name: String, val arguments: RealtimeJSON) : RhoOmniServerEvent

    /** A named tool reports what it's doing; logged, not spoken. */
    data class FunctionProgress(val callID: String, val caption: String) : RhoOmniServerEvent

    data class SessionWarning(val code: String, val message: String) : RhoOmniServerEvent

    /** `recoverable` closes reopen through `POST /v1/voice/session/{id}/resume`. */
    data class SessionClosed(val reason: String, val recoverable: Boolean) : RhoOmniServerEvent

    data class Error(val message: String, val code: String?, val retryable: Boolean) : RhoOmniServerEvent

    data object Ignored : RhoOmniServerEvent

    @Serializable
    private data class Envelope(
        val type: String,
        @SerialName("sessionID") val sessionID: String? = null,
        @SerialName("voiceSessionID") val voiceSessionID: String? = null,
        @SerialName("expiresAt") val expiresAt: Double? = null,
        @SerialName("utteranceID") val utteranceID: String? = null,
        val revision: Int? = null,
        val text: String? = null,
        val final: Boolean? = null,
        @SerialName("startMs") val startMs: Int? = null,
        @SerialName("endMs") val endMs: Int? = null,
        @SerialName("responseID") val responseID: String? = null,
        val delta: String? = null,
        val sequence: Int? = null,
        val chunk: String? = null,
        @SerialName("finishReason") val finishReason: String? = null,
        @SerialName("audibleDurationMs") val audibleDurationMs: Int? = null,
        @SerialName("callID") val callID: String? = null,
        val name: String? = null,
        val arguments: String? = null,
        val caption: String? = null,
        val code: String? = null,
        val message: String? = null,
        val reason: String? = null,
        val recoverable: Boolean? = null,
        val retryable: Boolean? = null,
    )

    companion object {
        /** Throws when the frame isn't JSON or has no `type`. */
        fun decode(data: ByteArray): RhoOmniServerEvent = decode(data.decodeToString())

        fun decode(text: String): RhoOmniServerEvent {
            val envelope = VoiceWireJson.decodeFromString(Envelope.serializer(), text)
            return when (envelope.type) {
                "session.started" -> SessionStarted(
                    sessionID = envelope.sessionID ?: "",
                    voiceSessionID = envelope.voiceSessionID ?: "",
                    expiresAt = envelope.expiresAt?.let(::instantOfEpochSeconds),
                )
                "user.speech.started" -> SpeechStarted
                "user.speech.stopped" -> SpeechStopped(envelope.utteranceID)
                "user.transcript" -> InputTranscript(
                    utteranceID = envelope.utteranceID ?: "",
                    revision = envelope.revision ?: 0,
                    text = envelope.text ?: "",
                    final = envelope.final ?: false,
                    startMs = envelope.startMs,
                    endMs = envelope.endMs,
                )
                "assistant.response.started" -> ResponseStarted(envelope.responseID ?: "")
                "assistant.transcript.delta" -> OutputTranscriptDelta(envelope.responseID ?: "", envelope.delta ?: "")
                "assistant.audio.delta" -> {
                    val pcm = envelope.chunk?.let(::decodeBase64OrNull) ?: return Ignored
                    OutputAudio(envelope.responseID ?: "", envelope.sequence ?: 0, pcm)
                }
                "assistant.response.done" -> ResponseDone(
                    responseID = envelope.responseID ?: "",
                    finishReason = envelope.finishReason ?: "completed",
                    audibleDurationMs = envelope.audibleDurationMs,
                )
                "function.call" -> {
                    val arguments = envelope.arguments?.let {
                        try { VoiceWireJson.parseToJsonElement(it) } catch (_: Exception) { null }
                    } ?: RealtimeJSONs.obj()
                    FunctionCall(envelope.callID ?: "", envelope.responseID, envelope.name ?: "", arguments)
                }
                "function.progress" -> FunctionProgress(envelope.callID ?: "", envelope.caption ?: "")
                "session.warning" -> SessionWarning(envelope.code ?: "", envelope.message ?: "")
                "session.closed" -> SessionClosed(envelope.reason ?: "closed", envelope.recoverable ?: false)
                "error" -> Error(
                    message = envelope.message ?: "The voice service reported an error.",
                    code = envelope.code,
                    retryable = envelope.retryable ?: false,
                )
                else -> Ignored
            }
        }
    }
}
