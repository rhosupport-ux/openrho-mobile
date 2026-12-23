package ai.opencode.core.sharing

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Settings › Sessions › Thinking: how the transcript shows a model's thoughts. The names are the account's own (`thinking`). */
@Serializable
enum class ThinkingView(val id: String) {
    @SerialName("open") Open("open"),

    /** “Thought for 43 s”, opened by a tap. */
    @SerialName("folded") Folded("folded"),

    @SerialName("hidden") Hidden("hidden"),
    ;

    companion object {
        fun of(id: String?): ThinkingView? = entries.firstOrNull { it.id == id }
    }
}
