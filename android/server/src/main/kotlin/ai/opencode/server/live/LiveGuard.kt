package ai.opencode.server.live

import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.GuardAnswer
import ai.opencode.server.model.GuardGrant
import ai.opencode.server.model.GuardLevel
import ai.opencode.server.model.GuardMode
import ai.opencode.server.model.GuardScope
import ai.opencode.server.model.GuardState
import ai.opencode.server.model.OpenCodePermissionReply
import kotlinx.serialization.Serializable

@Serializable
private data class AllowGuardedBody(
    val decision: OpenCodePermissionReply,
    val scope: GuardScope? = null,
    val level: GuardLevel? = null,
)

@Serializable
private data class GuardModeChoice(val mode: GuardMode)

@Serializable
private data class GuardModeBody(val choice: GuardModeChoice)

@Serializable
private data class GuardEverywherePayload(val state: GuardState)

internal suspend fun requestAllowGuarded(
    server: OpenCodeServer,
    sessionID: String,
    requestID: String,
    reply: OpenCodePermissionReply,
    answer: GuardAnswer,
) {
    perform(
        "/api/session/$sessionID/permission/$requestID/reply",
        method = "POST",
        body = encodedBody(
            AllowGuardedBody(
                decision = reply,
                scope = answer.scope.takeIf { reply == OpenCodePermissionReply.Always },
                level = answer.level,
            ),
            "permission response",
        ),
        server = server,
    )
}

internal suspend fun requestGuardState(server: OpenCodeServer, sessionID: String): GuardState? = guardRead {
    request<GuardState>("/api/session/$sessionID/guard", server = server)
}

internal suspend fun requestGuardEverywhere(server: OpenCodeServer): GuardState? = guardRead {
    request<GuardEverywherePayload>("/api/guard", server = server).state
}

internal suspend fun requestSetGuardMode(server: OpenCodeServer, sessionID: String, mode: GuardMode) {
    perform(
        "/api/session/$sessionID/guard",
        method = "PUT",
        body = encodedBody(GuardModeBody(GuardModeChoice(mode)), "guard choice"),
        server = server,
    )
}

internal suspend fun requestGuardGrants(server: OpenCodeServer): List<GuardGrant> =
    request<DataPayload<List<GuardGrant>>>("/api/guard/grant", server = server).data

internal suspend fun requestRemoveGuardGrant(server: OpenCodeServer, id: String) {
    perform("/api/guard/grant/${pathComponent(id)}", method = "DELETE", server = server)
}

private suspend fun <T> guardRead(read: suspend () -> T): T? = try {
    read()
} catch (error: OpenCodeClientError) {
    // From away an older one refuses what it doesn't know instead.
    if (error.statusCode == 404 || error.refusal == "machine_scope") null else throw error
}
