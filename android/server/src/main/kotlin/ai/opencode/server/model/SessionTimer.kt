// OpenRho origin: new file, iOS `SessionTimers.swift`.
package ai.opencode.server.model

import kotlinx.serialization.Serializable
import java.time.Instant

/** A timer (the computer says "automation") that a session set: it writes to a session, or runs something, by itself. */
@Serializable
data class SessionTimer(
    val id: String,
    val name: String,
    val trigger: Trigger,
    val status: String,
    /** Milliseconds since 1970. */
    val nextDueAt: Long? = null,
    val lastOutcome: String? = null,
) {
    /** @property every "5 minutes", in the computer's own words. */
    @Serializable
    data class Trigger(val type: String, val every: String? = null, val event: String? = null)

    val isPaused: Boolean get() = status == "paused"
    val next: Instant? get() = nextDueAt?.let(Instant::ofEpochMilli)
    val lastRunFailed: Boolean get() = lastOutcome == "failed"
}
