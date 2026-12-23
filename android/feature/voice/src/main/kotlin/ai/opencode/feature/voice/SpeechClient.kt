// OpenRho origin: new file for OpenRho's universal Listen (spec §13).
// The server has no confirmed REST speech route yet; support detection
// reports exactly what the server answers and synthesis is never faked.
package ai.opencode.feature.voice

import kotlinx.serialization.Serializable
import ai.opencode.core.sharing.shared
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeTransport
import ai.opencode.server.ServerLinkClient
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** One Listen synthesis: the stored response text, never a new coding-agent call. */
data class SpeechRequest(
    val text: String,
    val voiceID: String?,
    val engineID: String?,
    val modelID: String? = null,
) {
    val json: ByteArray
        get() {
            val body = linkedMapOf<String, kotlinx.serialization.json.JsonElement>()
            body["text"] = JsonPrimitive(text)
            voiceID?.let { body["voice"] = JsonPrimitive(it) }
            engineID?.let { body["engine"] = JsonPrimitive(it) }
            modelID?.let { body["model"] = JsonPrimitive(it) }
            return JsonObject(body).encodedBytes()
        }
}

/** Synthesized reply audio, ready for the player and the cache. */
class SpeechAudio(val bytes: ByteArray, val mimeType: String) {
    override fun equals(other: Any?): Boolean =
        other is SpeechAudio && bytes.contentEquals(other.bytes) && mimeType == other.mimeType

    override fun hashCode(): Int = 31 * bytes.contentHashCode() + mimeType.hashCode()
}

/** What a server last said of its speech route. */
enum class SpeechSupport { unknown, supported, unsupported }

/** A server's answer, and the [VoiceModelsCache.epoch] it was asked in: one from before a reconnect is asked again. */
@Serializable
data class SpeechSupportAnswer(val support: SpeechSupport, val epoch: Int)

/** Whether Listen shows on a server's replies: only once the server says it can speak. */
object SpeechSupportCache {
    /** Asks the server once per connection. Without an answer the last one stands, and the next session asks again. */
    suspend fun offersListen(server: OpenCodeServer, speech: SpeechClient): Boolean {
        val id = server.persistenceID
        val epoch = VoiceModelsCache.epoch(id)
        val answers = shared(VoiceSharedKeys.speechSupportByServer)
        if (answers.value[id]?.epoch != epoch) {
            val support = speech.support(server)
            if (support != SpeechSupport.unknown) answers.update { it + (id to SpeechSupportAnswer(support, epoch)) }
        }
        return answers.value[id]?.support == SpeechSupport.supported
    }
}

/** Why a Listen synthesis failed. Mirrors [RhoVoiceError]'s shape. */
sealed class SpeechError(message: String) : Exception(message) {
    data object UnsupportedRoute : SpeechError("This server needs a newer OpenRho for Listen")
    data class Failed(val status: Int) : SpeechError("Couldn’t synthesize this reply")

    val errorDescription: String get() = message ?: ""

    override fun fillInStackTrace(): Throwable = this
}

/**
 * The paired server's speech synthesis for Listen. Honest about availability: the
 * route probe answers `unsupported` only when the server says so (a 404), and a
 * failed synthesis surfaces instead of substituting silence or device TTS.
 */
class SpeechClient(
    /** Whether the server has `POST /v1/voice/speech` at all. */
    val support: suspend (server: OpenCodeServer) -> SpeechSupport,
    /** Throws [SpeechError] (or cancellation). */
    val synthesize: suspend (server: OpenCodeServer, request: SpeechRequest) -> SpeechAudio,
) {
    companion object Key : DependencyKey<SpeechClient> {
        const val speechPath = "/v1/voice/speech"

        private fun makeRequest(server: OpenCodeServer, path: String, body: ByteArray? = null): Request? {
            val url = dependency(ServerLinkClient).resolve(server).endpoint(path) ?: return null
            val builder = Request.Builder().url(url).header("Accept", "application/json, audio/*")
            if (body != null) {
                builder.header("Content-Type", "application/json")
                builder.method("POST", body.toRequestBody(voiceJsonMediaType))
            } else {
                builder.get()
            }
            server.authorize(builder)
            return builder.build()
        }

        private suspend fun send(request: Request, timeoutSeconds: Long): VoiceHttpResponse =
            dependency(OpenCodeTransport).request.withVoiceTimeout(timeoutSeconds).voiceSend(request)

        override val liveValue: SpeechClient = SpeechClient(
            support = { server ->
                val request = makeRequest(server, "/openapi.json")
                if (request == null) {
                    SpeechSupport.unknown
                } else {
                    try {
                        val response = send(request, 10)
                        when {
                            response.statusCode == 404 -> SpeechSupport.unsupported
                            response.statusCode !in 200..<300 -> SpeechSupport.unknown
                            else -> RhoVoiceSupportDetector.support(response.body, speechPath)
                                .let { if (it == ServerVoiceSupport.supported) SpeechSupport.supported else SpeechSupport.unsupported }
                        }
                    } catch (error: CancellationException) {
                        throw error
                    } catch (_: Exception) {
                        SpeechSupport.unknown
                    }
                }
            },
            synthesize = { server, speechRequest ->
                val request = makeRequest(server, speechPath, speechRequest.json)
                    ?: throw SpeechError.UnsupportedRoute
                val response = try {
                    send(request, 30)
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    throw SpeechError.Failed(0)
                }
                if (response.statusCode == 404) throw SpeechError.UnsupportedRoute
                val mimeType = response.header("Content-Type")?.substringBefore(';')?.trim()?.lowercase().orEmpty()
                if (response.statusCode !in 200..<300 || response.body.isEmpty() || !mimeType.startsWith("audio/")) {
                    throw SpeechError.Failed(response.statusCode)
                }
                SpeechAudio(response.body, mimeType)
            },
        )

        override val testValue: SpeechClient = SpeechClient(
            support = { SpeechSupport.unsupported },
            synthesize = { _, _ -> throw SpeechError.UnsupportedRoute },
        )
    }
}
