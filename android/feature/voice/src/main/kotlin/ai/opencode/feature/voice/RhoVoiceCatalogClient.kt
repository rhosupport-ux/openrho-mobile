// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import ai.opencode.core.sharing.shared
import ai.opencode.core.strings.localized
import ai.opencode.server.OpenCodeTransport
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.rhobear.RhobearAccountClient
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** One engine `GET /v1/voice/models` lists. */
@Serializable
data class RhoVoiceModel(
    val id: String,
    @SerialName("title") val name: String? = null,
    val available: Boolean = true,
)

/** One voice `GET /v1/voice/voices` lists; [credit] names whose voice it is, where its licence asks for that. */
@Serializable
data class RhoVoice(
    val id: String,
    @SerialName("title") val name: String? = null,
    val available: Boolean = true,
    val credit: String? = null,
)

/** What `api.rhobear.ai` answers about Omni. */
object RhoVoiceCatalog {
    const val engine = "rhobear-omni"
    const val modelsPath = "/v1/voice/models"
    const val voicesPath = "/v1/voice/voices"
    const val sessionPath = "/v1/voice/session"

    @Serializable
    private data class Models(val engines: List<RhoVoiceModel>)

    @Serializable
    private data class Voices(val voices: List<RhoVoice>)

    /** Whether Omni is open to this account at all. */
    fun offersOmni(models: List<RhoVoiceModel>): Boolean = models.any { it.available }

    /** Throws on an unreadable answer. */
    fun models(data: ByteArray): List<RhoVoiceModel> = VoiceWireJson.decodeFromString(Models.serializer(), data.decodeToString()).engines

    /** Throws on an unreadable answer. */
    fun voices(data: ByteArray): List<RhoVoice> = VoiceWireJson.decodeFromString(Voices.serializer(), data.decodeToString()).voices
}

/** What `POST /v1/voice/session` is asked for; [tools] is what this app can do itself right now. */
data class RhoVoiceSessionRequest(val model: String? = null, val voice: String? = null, val tools: List<String> = emptyList()) {
    val json: RealtimeJSON
        get() = JsonObject(
            buildMap {
                put("engine", JsonPrimitive(model ?: RhoVoiceCatalog.engine))
                put("transport", JsonPrimitive("livekit"))
                voice?.let { put("voice", JsonPrimitive(it)) }
                if (tools.isNotEmpty()) put("tools", JsonArray(tools.map(::JsonPrimitive)))
            },
        )
}

/**
 * What RHOBEAR last said of Omni: its list, empty while it isn't open to
 * this account, or nothing when it didn't answer. Kept under the connected
 * server's ID, so it is asked again with every connection.
 */
@Serializable
sealed interface RhoVoiceModelsAnswer {
    @Serializable
    data class Listed(override val models: List<RhoVoiceModel>) : RhoVoiceModelsAnswer

    @Serializable
    data object NoAnswer : RhoVoiceModelsAnswer

    val models: List<RhoVoiceModel> get() = (this as? Listed)?.models ?: emptyList()
}

@Serializable
sealed interface RhoVoicesAnswer {
    @Serializable
    data class Listed(override val voices: List<RhoVoice>) : RhoVoicesAnswer

    @Serializable
    data object NoAnswer : RhoVoicesAnswer

    val voices: List<RhoVoice> get() = (this as? Listed)?.voices ?: emptyList()
}

@Serializable
data class RhoVoiceSelection(val modelID: String? = null, val voiceID: String? = null)

/** Resolves persisted choices against the last answered catalogs; unanswered catalogs do not revoke. */
object RhoVoiceSelectionResolver {
    fun effective(serverID: String): RhoVoiceSelection {
        val selected = shared(VoiceSharedKeys.rhoVoiceSelectionByServer).value[serverID] ?: RhoVoiceSelection()
        val models = (shared(VoiceSharedKeys.rhoVoiceModelsByServer).value[serverID] as? RhoVoiceModelsAnswer.Listed)?.models
        val voices = (shared(VoiceSharedKeys.rhoVoicesByServer).value[serverID] as? RhoVoicesAnswer.Listed)?.voices
        return RhoVoiceSelection(
            modelID = selected.modelID?.takeIf { id -> models?.any { it.available && it.id == id } != false },
            voiceID = selected.voiceID?.takeIf { id -> voices?.any { it.available && it.id == id } != false },
        )
    }
}

/** rhobear-omni catalog answers, kept like [VoiceModelsCache]: epochs on reconnect. */
object RhoVoiceModelsCache {
    fun epoch(serverID: String): Int = shared(VoiceSharedKeys.rhoVoiceModelsEpochs).value[serverID] ?: 0

    fun record(answer: RhoVoiceModelsAnswer, serverID: String, asked: Int): Boolean {
        val answers = shared(VoiceSharedKeys.rhoVoiceModelsByServer)
        if (asked != epoch(serverID)) return false
        // A current list that withdraws the saved model clears it, so a later reconnect or
        // unanswered refresh can't bring it back. A stale epoch never gets here.
        if (answer is RhoVoiceModelsAnswer.Listed) {
            forgetRevoked(serverID) { it.copy(modelID = it.modelID?.takeIf { id -> answer.models.any { m -> m.available && m.id == id } }) }
        }
        if (answers.value[serverID] == answer) return false
        answers.update { it + (serverID to answer) }
        return true
    }

    /** As [record], for the voices list (asked under the same epoch). */
    fun recordVoices(answer: RhoVoicesAnswer, serverID: String, asked: Int): Boolean {
        val answers = shared(VoiceSharedKeys.rhoVoicesByServer)
        if (asked != epoch(serverID)) return false
        if (answer is RhoVoicesAnswer.Listed) {
            forgetRevoked(serverID) { it.copy(voiceID = it.voiceID?.takeIf { id -> answer.voices.any { v -> v.available && v.id == id } }) }
        }
        if (answers.value[serverID] == answer) return false
        answers.update { it + (serverID to answer) }
        return true
    }

    private fun forgetRevoked(serverID: String, keep: (RhoVoiceSelection) -> RhoVoiceSelection) {
        shared(VoiceSharedKeys.rhoVoiceSelectionByServer).update { all ->
            val saved = all[serverID] ?: return@update all
            val kept = keep(saved)
            if (kept == saved) all else all + (serverID to kept)
        }
    }

    fun invalidate(serverID: String) {
        shared(VoiceSharedKeys.rhoVoiceModelsEpochs).update { it + (serverID to ((it[serverID] ?: 0) + 1)) }
        shared(VoiceSharedKeys.rhoVoiceModelsByServer).update { it - serverID }
        shared(VoiceSharedKeys.rhoVoicesByServer).update { it - serverID }
    }
}

/** The way into one call. [token] opens the room for a minute after it was made: never kept, never in a log. */
data class RhoVoiceSession(val id: String, val url: String, val token: String) {
    override fun toString() = "RhoVoiceSession($id)"

    companion object {
        /** `{session: {id}, transport: {type: "livekit", url, token}}`. */
        fun parse(data: ByteArray): RhoVoiceSession {
            val root = VoiceWireJson.parseToJsonElement(data.decodeToString()) as? JsonObject
            val transport = root?.get("transport") as? JsonObject
            require(transport?.get("type")?.stringValue == "livekit")
            return RhoVoiceSession(
                id = requireNotNull((root["session"] as? JsonObject)?.get("id")?.stringValue),
                url = requireNotNull(transport["url"]?.stringValue),
                token = requireNotNull(transport["token"]?.stringValue),
            )
        }
    }
}

/** Why an Omni call didn't open. */
sealed class RhoVoiceError(message: String) : Exception(message) {
    class SignIn : RhoVoiceError(localized(R.string.voice_omni_sign_in))
    class NotOpen : RhoVoiceError(localized(R.string.voice_omni_not_open))
    data object InvalidResponse : RhoVoiceError("Couldn’t start voice: The server returned an invalid response.")

    /** RHOBEAR's own finished sentence: no credit left, many people talking, an app too old. */
    data class Rejected(val status: Int, override val message: String) : RhoVoiceError(message) {
        /** The call this phone wants back into has ended. */
        val isOver: Boolean get() = status == 410 || status == 404
    }

    override fun fillInStackTrace(): Throwable = this
}

/**
 * Omni at `api.rhobear.ai`, with the RHOBEAR account this phone is signed in with: a paired
 * computer has no part in it. Until it opens, [models] is empty and Omni stays hidden.
 */
class RhoVoiceCatalogClient(
    /** Null when RHOBEAR doesn't answer; empty when Omni isn't open to this account, or nobody is signed in. */
    val models: suspend () -> List<RhoVoiceModel>?,
    val voices: suspend () -> List<RhoVoice>?,
    /** Throws [RhoVoiceError]. */
    val createSession: suspend (request: RhoVoiceSessionRequest) -> RhoVoiceSession,
    /** A new way into the same call. Throws [RhoVoiceError]. */
    val resumeSession: suspend (id: String) -> RhoVoiceSession,
    /** Ends the call; failures are logged, never thrown. */
    val endSession: suspend (id: String) -> Unit,
) {
    companion object Key : DependencyKey<RhoVoiceCatalogClient> {
        /** Null when nobody is signed in. */
        private suspend fun ask(path: String, body: ByteArray? = null, timeoutSeconds: Long = 10): VoiceHttpResponse? {
            val account = shared(ServerSharedKeys.rhobearAccount).value ?: return null
            val request = Request.Builder().url((FilmApi.url ?: RhobearAccountClient.DEFAULT_BASE_URL) + path)
                .header("Accept", "application/json")
                .header("Authorization", "Bearer ${account.token}")
            if (body != null) request.post(body.toRequestBody(voiceJsonMediaType))
            return dependency(OpenCodeTransport).request.withVoiceTimeout(timeoutSeconds).voiceSend(request.build())
        }

        private suspend fun <T> list(path: String, parse: (ByteArray) -> List<T>): List<T>? = try {
            val response = ask(path)
            if (response == null || response.statusCode != 200) emptyList() else parse(response.body)
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            null
        }

        private suspend fun open(path: String, body: ByteArray): RhoVoiceSession {
            val response = try {
                ask(path, body, timeoutSeconds = 15) ?: throw RhoVoiceError.SignIn()
            } catch (error: IOException) {
                throw RhoVoiceError.Rejected(0, ServerVoiceError.formattedMessage(error.localizedMessage ?: error::class.java.simpleName, 0))
            }
            if (response.statusCode !in 200..<300) {
                AppLog.voice.notice { "Omni call HTTP ${response.statusCode}" }
                // Without the route at all, the answer names no reason of its own.
                val said = ServerVoiceError.extractServerMessage(response.body)
                throw when {
                    response.statusCode == 401 -> RhoVoiceError.SignIn()
                    response.statusCode == 404 && path == RhoVoiceCatalog.sessionPath -> RhoVoiceError.NotOpen()
                    else -> RhoVoiceError.Rejected(response.statusCode, said ?: ServerVoiceError.formattedMessage(null, response.statusCode))
                }
            }
            return try { RhoVoiceSession.parse(response.body) } catch (_: Exception) { throw RhoVoiceError.InvalidResponse }
        }

        override val liveValue: RhoVoiceCatalogClient = RhoVoiceCatalogClient(
            models = { list(RhoVoiceCatalog.modelsPath, RhoVoiceCatalog::models) },
            voices = { list(RhoVoiceCatalog.voicesPath, RhoVoiceCatalog::voices) },
            createSession = { open(RhoVoiceCatalog.sessionPath, it.json.encodedBytes()) },
            resumeSession = { open("${RhoVoiceCatalog.sessionPath}/$it/resume", ByteArray(0)) },
            endSession = { id ->
                try {
                    ask("${RhoVoiceCatalog.sessionPath}/$id/end", ByteArray(0), timeoutSeconds = 5)
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    AppLog.voice.notice("Ending an Omni call failed; RHOBEAR ends it by itself")
                }
            },
        )

        override val testValue: RhoVoiceCatalogClient = RhoVoiceCatalogClient(
            models = { null },
            voices = { null },
            createSession = { throw RhoVoiceError.InvalidResponse },
            resumeSession = { throw RhoVoiceError.InvalidResponse },
            endSession = { },
        )
    }
}
