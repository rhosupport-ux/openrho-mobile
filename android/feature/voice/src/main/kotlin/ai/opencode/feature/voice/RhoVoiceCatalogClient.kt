// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
// Catalog and session routes: docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md §8.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import ai.opencode.core.sharing.shared
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeTransport
import ai.opencode.server.ServerLinkClient
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.longOrNull
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.time.Instant

/** One model `GET /v1/voice/models` lists. `available` means this account may use it. */
@Serializable
data class RhoVoiceModel(
    val id: String,
    val name: String? = null,
    val available: Boolean,
    /** `included`, `upgrade`, … — shown as-is; never inferred client-side. */
    val entitlement: String? = null,
)

/** One voice `GET /v1/voice/voices` lists. */
@Serializable
data class RhoVoice(
    val id: String,
    val name: String? = null,
    val available: Boolean,
)

/** The catalog routes' envelopes and helpers. */
object RhoVoiceCatalog {
    const val modelsPath = "/v1/voice/models"
    const val voicesPath = "/v1/voice/voices"
    const val sessionPath = "/v1/voice/session"

    @Serializable
    data class ModelsEnvelope(val data: ModelsPayload) {
        @Serializable
        data class ModelsPayload(val models: List<RhoVoiceModel>)
    }

    @Serializable
    data class VoicesEnvelope(val data: VoicesPayload) {
        @Serializable
        data class VoicesPayload(val voices: List<RhoVoice>)
    }

    /** Whether the server offers rhobear-omni to this account at all. */
    fun offersOmni(models: List<RhoVoiceModel>): Boolean = models.any { it.available }

    /** Throws on an unreadable answer. */
    fun models(data: ByteArray): List<RhoVoiceModel> =
        VoiceWireJson.decodeFromString(ModelsEnvelope.serializer(), data.decodeToString()).data.models

    /** Throws on an unreadable answer. */
    fun voices(data: ByteArray): List<RhoVoice> =
        VoiceWireJson.decodeFromString(VoicesEnvelope.serializer(), data.decodeToString()).data.voices
}

object RhoVoiceSupportDetector {
    const val routePath = RhoVoiceCatalog.sessionPath

    /** Parses an OpenAPI 3 document for `POST /v1/voice/session`. */
    fun support(openAPIJSON: ByteArray): ServerVoiceSupport = support(openAPIJSON, routePath)

    /** Parses an OpenAPI 3 document for `POST [routePath]`. */
    fun support(openAPIJSON: ByteArray, routePath: String): ServerVoiceSupport {
        val root = try { VoiceWireJson.parseToJsonElement(openAPIJSON.decodeToString()) } catch (_: Exception) { null }
        val top = root as? JsonObject ?: return ServerVoiceSupport.unknown
        val paths = top["paths"] as? JsonObject ?: return ServerVoiceSupport.unknown
        val operations = paths[routePath] as? JsonObject
        if (operations != null && operations["post"] != null) return ServerVoiceSupport.supported
        return ServerVoiceSupport.unsupported
    }
}

/** Optional catalog choices for `POST /v1/voice/session`; nulls are left out. */
data class RhoVoiceSessionRequest(
    val model: String? = null,
    val voice: String? = null,
) {
    val json: RealtimeJSON
        get() {
            val body = linkedMapOf<String, JsonElement>()
            model?.let { body["model"] = JsonPrimitive(it) }
            voice?.let { body["voice"] = JsonPrimitive(it) }
            return JsonObject(body)
        }
}

/** Where the omni engine's WebSocket lives, as the server negotiated it. */
data class RhoOmniTarget(val url: String, val token: String)

/**
 * What a server last said of its omni catalog: its list, empty when it has
 * no such route, or nothing when it didn't answer.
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

/** A started or resumed omni voice session. */
data class RhoVoiceSession(
    val voiceSessionID: String,
    val transport: RhoOmniTarget,
    val expiresAt: Instant?,
)

/** `{data: {voiceSessionID, expiresAt?, transport}}`. */
object RhoVoiceSessionEnvelope {
    fun parse(data: ByteArray): RhoVoiceSession {
        val root = VoiceWireJson.parseToJsonElement(data.decodeToString()) as? JsonObject ?: throw IllegalArgumentException()
        val payload = root["data"] as? JsonObject ?: throw IllegalArgumentException()
        val id = payload["voiceSessionID"]?.stringValue ?: throw IllegalArgumentException()
        val transport = payload["transport"] as? JsonObject ?: throw IllegalArgumentException()
        if (transport["type"]?.stringValue != "websocket") throw IllegalArgumentException()
        val url = transport["url"]?.stringValue ?: throw IllegalArgumentException()
        val token = transport["token"]?.stringValue ?: throw IllegalArgumentException()
        val expiresAt = when (val value = payload["expiresAt"]) {
            null, kotlinx.serialization.json.JsonNull -> null
            is JsonPrimitive -> value.longOrNull ?: throw IllegalArgumentException("expiresAt")
            else -> throw IllegalArgumentException("expiresAt")
        }
        return RhoVoiceSession(id, RhoOmniTarget(url, token), expiresAt?.let(Instant::ofEpochSecond))
    }
}

/** Why an omni catalog or session call failed. Mirrors [ServerVoiceError]'s shape. */
sealed class RhoVoiceError(message: String) : Exception(message) {
    data object UnsupportedRoute : RhoVoiceError(unsupportedServerNotice)
    data object InvalidServerURL : RhoVoiceError("Couldn’t start voice: Enter a valid HTTP or HTTPS server URL.")
    data class Rejected(val status: Int, override val message: String) : RhoVoiceError(message)
    data object InvalidResponse : RhoVoiceError("Couldn’t start voice: The server returned an invalid response.")

    /** §12: the account may not start omni voice until it renews or upgrades. */
    data class EntitlementBlocked(val entitlement: RhoVoiceEntitlement) : RhoVoiceError(
        entitlement.renewURL?.let { "RHOBEAR Omni voice isn’t included in this account. Renew or upgrade at $it" }
            ?: "RHOBEAR Omni voice isn’t included in this account.",
    )

    val errorDescription: String get() = message ?: ""

    override fun fillInStackTrace(): Throwable = this

    companion object {
        const val unsupportedServerNotice = "This server needs a newer OpenRho for RHOBEAR Omni voice"

        fun fromHTTPResponse(statusCode: Int, data: ByteArray): RhoVoiceError {
            if (statusCode == 404) return UnsupportedRoute
            val extracted = ServerVoiceError.extractServerMessage(data)
            return Rejected(status = statusCode, message = ServerVoiceError.formattedMessage(extracted, statusCode))
        }
    }
}

/**
 * The paired server's omni catalog and session negotiation. Answers stay
 * honest: empty from a server without the route (a 404), null when it
 * doesn't answer or answers otherwise. A session start is not repeated.
 */
class RhoVoiceCatalogClient(
    /** Whether the server has `POST /v1/voice/session` at all. */
    val checkSupport: suspend (server: OpenCodeServer) -> ServerVoiceSupport,
    /** The omni models the server lists for this account. */
    val models: suspend (server: OpenCodeServer) -> List<RhoVoiceModel>?,
    /** The omni voices the server lists for this account. */
    val voices: suspend (server: OpenCodeServer) -> List<RhoVoice>?,
    /** Throws [RhoVoiceError]. */
    val createSession: suspend (server: OpenCodeServer, request: RhoVoiceSessionRequest) -> RhoVoiceSession,
    /** Throws [RhoVoiceError]. */
    val resumeSession: suspend (server: OpenCodeServer, voiceSessionID: String) -> RhoVoiceSession,
    /** Ends the session; failures are logged, never thrown. */
    val endSession: suspend (server: OpenCodeServer, voiceSessionID: String) -> Unit,
) {
    companion object Key : DependencyKey<RhoVoiceCatalogClient> {
        private fun makeRequest(
            server: OpenCodeServer,
            path: String,
            method: String = "GET",
            body: ByteArray? = null,
        ): Request? {
            val url = dependency(ServerLinkClient).resolve(server).endpoint(path) ?: return null
            val builder = Request.Builder().url(url).header("Accept", "application/json")
            if (body != null) {
                builder.header("Content-Type", "application/json")
                builder.method(method, body.toRequestBody(voiceJsonMediaType))
            } else {
                builder.method(method, null)
            }
            server.authorize(builder)
            return builder.build()
        }

        private suspend fun send(request: Request, timeoutSeconds: Long): VoiceHttpResponse =
            dependency(OpenCodeTransport).request.withVoiceTimeout(timeoutSeconds).voiceSend(request)

        /** Null on transport failure or a non-2xx other than 404; throws [RhoVoiceError] on refusal. */
        private suspend fun <T> get(server: OpenCodeServer, path: String, parse: (ByteArray) -> T): T? {
            val request = makeRequest(server, path) ?: return null
            val response = try {
                send(request, 10)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                return null
            }
            if (response.statusCode == 404) return null
            if (response.statusCode !in 200..<300) return null
            return try { parse(response.body) } catch (_: Exception) { null }
        }

        private suspend fun postSession(server: OpenCodeServer, path: String, body: ByteArray?): RhoVoiceSession {
            val request = makeRequest(server, path, method = "POST", body = body)
                ?: throw RhoVoiceError.InvalidServerURL
            val response = try {
                send(request, 15)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                throw RhoVoiceError.Rejected(
                    status = 0,
                    message = ServerVoiceError.formattedMessage(error.localizedMessage ?: error::class.java.simpleName, 0),
                )
            }
            if (response.statusCode !in 200..<300) {
                AppLog.voice.notice { "Rho voice session HTTP ${response.statusCode}" }
                throw RhoVoiceError.fromHTTPResponse(response.statusCode, response.body)
            }
            try {
                return RhoVoiceSessionEnvelope.parse(response.body)
            } catch (_: Exception) {
                throw RhoVoiceError.InvalidResponse
            }
        }

        override val liveValue: RhoVoiceCatalogClient = RhoVoiceCatalogClient(
            checkSupport = { server ->
                val request = makeRequest(server, "/openapi.json")
                if (request == null) {
                    ServerVoiceSupport.unknown
                } else {
                    try {
                        val response = send(request, 10)
                        when {
                            response.statusCode == 404 -> ServerVoiceSupport.unsupported
                            response.statusCode !in 200..<300 -> ServerVoiceSupport.unknown
                            else -> RhoVoiceSupportDetector.support(response.body)
                        }
                    } catch (error: CancellationException) {
                        throw error
                    } catch (_: Exception) {
                        ServerVoiceSupport.unknown
                    }
                }
            },
            models = models@{ server ->
                val request = makeRequest(server, RhoVoiceCatalog.modelsPath) ?: return@models null
                val response = try {
                    send(request, 10)
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    return@models null
                }
                // A server without the list has no catalog at all; anything else is unknown.
                if (response.statusCode == 404) return@models emptyList()
                if (response.statusCode !in 200..<300) return@models null
                try {
                    RhoVoiceCatalog.models(response.body)
                } catch (_: Exception) {
                    null
                }
            },
            voices = voices@{ server ->
                val request = makeRequest(server, RhoVoiceCatalog.voicesPath) ?: return@voices null
                val response = try {
                    send(request, 10)
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    return@voices null
                }
                if (response.statusCode == 404) return@voices emptyList()
                if (response.statusCode !in 200..<300) return@voices null
                try {
                    RhoVoiceCatalog.voices(response.body)
                } catch (_: Exception) {
                    null
                }
            },
            createSession = { server, sessionRequest ->
                postSession(server, RhoVoiceCatalog.sessionPath, sessionRequest.json.encodedBytes())
            },
            resumeSession = { server, voiceSessionID ->
                postSession(server, "${RhoVoiceCatalog.sessionPath}/$voiceSessionID/resume", ByteArray(0))
            },
            endSession = { server, voiceSessionID ->
                val request = makeRequest(server, "${RhoVoiceCatalog.sessionPath}/$voiceSessionID/end", method = "POST", body = ByteArray(0))
                if (request != null) {
                    try {
                        send(request, 5)
                    } catch (error: CancellationException) {
                        throw error
                    } catch (_: Exception) {
                        AppLog.voice.notice("Ending a Rho voice session failed; the server expires it")
                    }
                }
            },
        )

        override val testValue: RhoVoiceCatalogClient = RhoVoiceCatalogClient(
            checkSupport = { ServerVoiceSupport.unknown },
            models = { null },
            voices = { null },
            createSession = { _, _ -> throw RhoVoiceError.UnsupportedRoute },
            resumeSession = { _, _ -> throw RhoVoiceError.UnsupportedRoute },
            endSession = { _, _ -> },
        )
    }
}
