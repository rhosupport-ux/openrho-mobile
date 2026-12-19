// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
// Entitlement boundary: docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md §12.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeTransport
import ai.opencode.server.ServerLinkClient
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import okhttp3.Request

/** The account's omni voice entitlement, as the server states it (§12). */
@Serializable
data class RhoVoiceEntitlement(
    val allowed: Boolean,
    val plan: String? = null,
    /** Where the person renews or upgrades, when the server offers a path. */
    val renewURL: String? = null,
)

/** `{data: {voice: {allowed, plan?, renewURL?}}}`. */
object RhoAccountEntitlement {
    const val routePath = "/v1/account/entitlement"

    @Serializable
    private data class Envelope(val data: Payload) {
        @Serializable
        data class Payload(val voice: RhoVoiceEntitlement? = null)
    }

    /** Null on anything unreadable or absent: unknown, never inferred. */
    fun parse(data: ByteArray): RhoVoiceEntitlement? = try {
        VoiceWireJson.decodeFromString(Envelope.serializer(), data.decodeToString()).data.voice
    } catch (_: Exception) {
        null
    }
}

/**
 * The paired server's account boundary for voice. The app never computes a
 * balance or invents access: an explicit `allowed = false` blocks with the
 * server's own renewal path; unknown (null) lets the attempt through, and
 * the server's answer on `POST /v1/voice/session` stays the final word.
 */
class RhoAccountClient(
    /** The account's omni voice entitlement; null when the server can't say. */
    val entitlement: suspend (server: OpenCodeServer) -> RhoVoiceEntitlement?,
) {
    companion object Key : DependencyKey<RhoAccountClient> {
        override val liveValue: RhoAccountClient = RhoAccountClient(
            entitlement = { server ->
                val url = dependency(ServerLinkClient).resolve(server).endpoint(RhoAccountEntitlement.routePath) ?: return@RhoAccountClient null
                val builder = Request.Builder().url(url).header("Accept", "application/json")
                server.authorize(builder)
                val response = try {
                    dependency(OpenCodeTransport).request.withVoiceTimeout(10).voiceSend(builder.build())
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    return@RhoAccountClient null
                }
                if (response.statusCode !in 200..<300) return@RhoAccountClient null
                RhoAccountEntitlement.parse(response.body)
            },
        )

        override val testValue: RhoAccountClient = RhoAccountClient(entitlement = { null })
    }
}
