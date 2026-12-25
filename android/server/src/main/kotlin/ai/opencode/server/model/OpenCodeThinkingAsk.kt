package ai.opencode.server.model

/** What to do about a thought that has gone on for long. */
enum class OpenCodeThinkingAsk(val wire: String) {
    /** Answer with what it has. Only this answer thinks less. */
    Answer("answer"),

    /** Go on one level lower, and stay there. */
    Less("less"),
}
