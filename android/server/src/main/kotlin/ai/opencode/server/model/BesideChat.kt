// OpenRho origin: new file, the side chat of a live talk.
package ai.opencode.server.model

import kotlinx.serialization.json.JsonObject

/**
 * A read-only copy of a chat that is at work. What is asked in a talk meanwhile is answered there, by the same model,
 * and the work is never disturbed.
 */
data class BesideChat(
    val session: OpenCodeSession,
    /** The main chat's last message when it was made: what came later the side chat has to be told. */
    val since: String?,
)

/** What a side chat is told with every question: read from the main chat at that moment. */
data class BesideNotes(
    /** As the server takes them: `asked`, `said`, `changed`, `ran`, `todo`, `now`, `before`, `waiting`. */
    val main: JsonObject,
    val isWorking: Boolean,
    /** How its last run ended: `succeeded`, `failed` or `interrupted`. */
    val outcome: String? = null,
)

/** What a side chat did for the person in the main chat. The app says it, not the model. */
sealed interface BesideAct {
    data class Told(val words: String) : BesideAct
    data object Stopped : BesideAct
    /** There was nothing to stop. */
    data object Idle : BesideAct
}
