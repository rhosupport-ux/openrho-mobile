package ai.opencode.server.live

import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.internal.WireJson
import ai.opencode.server.model.PushedBranch
import ai.opencode.server.model.PushedWork
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import java.net.URI

@Serializable
internal data class PushedPayload(val access: String? = null, val items: List<JsonElement> = emptyList()) {
    @Serializable
    data class Item(
        val sessionID: String, val repo: String, val branch: String, val base: String? = null,
        val at: Double? = null, val files: Int? = null, val additions: Int? = null, val deletions: Int? = null,
        val page: String? = null, val pull: Pull? = null, val live: String? = null,
    )

    @Serializable
    data class Pull(
        val number: Int, val title: String? = null, val state: String? = null, val url: String? = null,
        val checks: Checks? = null, val review: String? = null, val conflict: Boolean? = null,
    )

    @Serializable
    data class Checks(val failed: Int? = null, val running: Int? = null)

    fun work() = PushedWork(
        access = PushedWork.Access.entries.firstOrNull { it.wire == access } ?: PushedWork.Access.NotAsked,
        // One item this app can't read never hides the others.
        items = items.mapNotNull { element ->
            val item = runCatching { WireJson.decodeFromJsonElement(Item.serializer(), element) }.getOrNull() ?: return@mapNotNull null
            PushedBranch(
                sessionID = item.sessionID, repo = item.repo, branch = item.branch, base = item.base,
                files = item.files ?: 0, additions = item.additions ?: 0, deletions = item.deletions ?: 0,
                page = web(item.page),
                pull = item.pull?.let {
                    PushedBranch.Pull(
                        number = it.number, title = it.title.orEmpty(), state = it.state.orEmpty(), url = web(it.url),
                        failed = it.checks?.failed ?: 0, running = it.checks?.running ?: 0, review = it.review,
                        conflict = it.conflict == true,
                    )
                },
                isLive = item.live != null, site = web(item.live), at = item.at ?: 0.0,
            )
        }.sortedByDescending { it.at },
    )

    /** Only a secure web address is ever opened. */
    private fun web(text: String?): String? = text?.takeIf { address ->
        runCatching { URI(address) }.getOrNull()?.let { it.scheme.equals("https", ignoreCase = true) && !it.host.isNullOrEmpty() } == true
    }
}

/**
 * One chat (GitHub is asked now), or with null every chat as last seen. Null from a computer
 * without this list, or one that keeps it from this phone.
 */
internal suspend fun requestPushedWork(server: OpenCodeServer, sessionID: String?): PushedWork? = try {
    request<PushedPayload>("/api/vcs/pushed", query = listOfNotNull(sessionID?.let { "sessionID" to it }), server = server).work()
} catch (error: OpenCodeClientError) {
    if (error.statusCode == 404 || error.statusCode == 403) null else throw error
}
