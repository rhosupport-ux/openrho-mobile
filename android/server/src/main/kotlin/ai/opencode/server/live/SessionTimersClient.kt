// OpenRho origin: new file, iOS `SessionTimers.swift`.
package ai.opencode.server.live

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.SessionTimer
import ai.opencode.server.retry.RequestIdempotency

/** The timers a session set on its computer (`/api/experimental/automation`). */
class SessionTimersClient(
    /** Without the ones that are over. Null when the computer has no timers, turned them off, or didn't answer. */
    val list: suspend (server: OpenCodeServer, sessionID: String) -> List<SessionTimer>? = { _, _ -> null },
    val setPaused: suspend (server: OpenCodeServer, id: String, paused: Boolean) -> Unit = { _, _, _ -> },
    val delete: suspend (server: OpenCodeServer, id: String) -> Unit = { _, _ -> },
) {
    companion object Key : DependencyKey<SessionTimersClient> {
        override val liveValue = SessionTimersClient(::requestTimers, ::requestSetTimerPaused, ::requestDeleteTimer)
        override val testValue = SessionTimersClient()
    }
}

private const val TIMERS = "/api/experimental/automation"

private suspend fun requestTimers(server: OpenCodeServer, sessionID: String): List<SessionTimer>? = try {
    request<DataPayload<List<SessionTimer>>>(TIMERS, query = listOf("sessionID" to sessionID), server = server).data.filter { it.status != "done" }
} catch (_: OpenCodeClientError) {
    null
}

private suspend fun requestSetTimerPaused(server: OpenCodeServer, id: String, paused: Boolean) {
    perform("$TIMERS/$id/${if (paused) "pause" else "resume"}", method = "POST", idempotency = RequestIdempotency.Idempotent, server = server)
}

private suspend fun requestDeleteTimer(server: OpenCodeServer, id: String) {
    perform("$TIMERS/$id", method = "DELETE", server = server)
}
