package ai.opencode.server.model

import kotlinx.serialization.Serializable

/** What the person said about themself in the first start or under You › About you. */
@Serializable
data class StartAnswers(
    val job: String? = null,
    /** `builder` (the code and commands) or `results`. */
    val view: String? = null,
    /** What they ticked under "Give it hands", by name. */
    val hands: List<String> = emptyList(),
    /** Changed under You: it replaces what the computer has. */
    val replaces: Boolean = false,
    /** The computers that have heard it. */
    val told: Set<String> = emptySet(),
    /** Went past the first start without a computer: the tabs show at the next launch too. */
    val lookedAround: Boolean = false,
) {
    /** [job] as the computer's About you calls it. */
    val role: String?
        get() = when (job) {
            "business" -> "business_owner"
            "teacher" -> "educator"
            "games" -> "game_maker"
            else -> job
        }
}
