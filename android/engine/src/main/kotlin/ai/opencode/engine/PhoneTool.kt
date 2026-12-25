package ai.opencode.engine

import kotlinx.serialization.json.JsonObject

/** A tool the app hands in: one MCP tool, or one of the app's own (iOS `PhoneTool`). [schema] is the tool's JSON Schema as the server sent it. */
class PhoneTool(
    val name: String,
    val summary: String,
    val schema: JsonObject,
    /** [Effect.Writes] for anything that sends, buys, changes or deletes. When the server doesn't say, use [Effect.Writes]. */
    val effect: Effect,
    val run: suspend (argumentsJSON: String) -> String,
) {
    enum class Effect { Reads, Writes }
}

/** What the person said about one call. */
enum class ToolAnswer { Yes, Always, No }

data class ToolQuestion(
    val tool: String,
    val effect: PhoneTool.Effect,
    val argumentsJSON: String,
    /** True while text written by a stranger (a mail, a web page) is in this chat. */
    val strangersTextInChat: Boolean,
)

/**
 * The rule for asking, kept apart from any model so it can be tested by itself (iOS `ToolGate`).
 *
 * Every tool asks until the person says "always". While a stranger's text is in the chat, "always"
 * does not count: a mail can't use yesterday's yes. Not even for a tool that only reads, since what
 * it is asked goes out to the connector and could carry this chat's words with it.
 */
class ToolGate(always: Set<String> = emptySet(), history: List<PhoneMessage> = emptyList()) {
    private val always = always.toMutableSet()

    /** A reopened chat still holds the strangers' texts its tools brought back. */
    var strangersTextInChat = history.any { it is PhoneMessage.Tool }
        private set

    fun mustAsk(tool: String): Boolean = tool !in always || strangersTextInChat

    fun record(answer: ToolAnswer, tool: String) {
        if (answer == ToolAnswer.Always) always += tool
    }

    /** Everything a tool brings back was written outside this chat. */
    fun sawToolOutput() {
        strangersTextInChat = true
    }
}
