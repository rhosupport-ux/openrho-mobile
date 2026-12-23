package ai.opencode.server.rhobear

import java.time.Instant
import java.time.format.DateTimeParseException

/**
 * Why the server in use can't be reached, once that's known: the phone has no network, or the relay says what became
 * of a signed-in computer.
 */
data class ServerAbsence(val reason: Reason, val lastSeen: Instant? = null) {
    enum class Reason {
        /** OpenRho was quit there. */
        Closed,

        /** Phone access was turned off there. */
        SwitchedOff,

        /** It left without a word: off, asleep, or without internet. */
        Lost,

        /** Not connected to the relay, and nobody knows why (an older OpenRho). */
        NotConnected,
        NoInternet,
    }
}

/** Why it can't be reached, or null while it's connected. */
val RhobearMachine.absence: ServerAbsence?
    get() = if (online) {
        null
    } else {
        ServerAbsence(
            reason = when (away) {
                "closed" -> ServerAbsence.Reason.Closed
                "switched_off" -> ServerAbsence.Reason.SwitchedOff
                "lost" -> ServerAbsence.Reason.Lost
                else -> ServerAbsence.Reason.NotConnected
            },
            lastSeen = lastSeenAt?.let { try { Instant.parse(it) } catch (_: DateTimeParseException) { null } },
        )
    }
