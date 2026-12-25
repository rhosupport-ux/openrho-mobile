package ai.opencode.server.live

import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.StartAnswers
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive

@Serializable
internal data class AboutYouState(val account: String? = null, val profile: Profile? = null) {
    @Serializable
    data class Profile(
        val role: String? = null,
        @SerialName("view_mode") val view: String? = null,
        val answers: Apps = Apps(),
        val revision: String,
    )

    @Serializable
    data class Apps(val openrho: Own? = null)

    @Serializable
    data class Own(val remember: Boolean? = null)
}

/** What [answers] adds to the computer's About you; null when there is nothing to add. Without [replaces] an answer already there stays. */
internal fun aboutYouChange(now: AboutYouState, answers: StartAnswers, replaces: Boolean): JsonElement? {
    val was = now.profile
    val role = answers.role?.takeIf { (replaces || was?.role == null) && it != was?.role }
    val view = answers.view?.takeIf { (replaces || was?.view == null) && it != was?.view }
    if (role == null && view == null) return null
    return buildJsonObject {
        put("account", now.account?.let(::JsonPrimitive) ?: JsonNull)
        put("revision", was?.revision?.let(::JsonPrimitive) ?: JsonNull)
        put("fields", buildJsonObject {
            role?.let { put("role", it) }
            view?.let { put("view_mode", it) }
            // The phone's page says the AI will know it; a "no" said on the computer stays a no.
            if (was?.answers?.openrho?.remember == null) put("answers", buildJsonObject { put("remember", true) })
        })
    }
}

/** Tells the computer's AI who it talks to. Asks for what is there first, so nothing written on the computer is lost. */
internal suspend fun requestTellAboutYou(server: OpenCodeServer, answers: StartAnswers, replaces: Boolean) {
    val path = "/api/experimental/rhobear/profile"
    val now = request<AboutYouState?>(path, server = server) ?: return
    val change = aboutYouChange(now, answers, replaces) ?: return
    perform(path, method = "PUT", body = encodedBody(change), server = server)
}
