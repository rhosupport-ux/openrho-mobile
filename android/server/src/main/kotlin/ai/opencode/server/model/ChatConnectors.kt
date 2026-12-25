package ai.opencode.server.model

/** The person's connectors as one chat has them (`GET /api/experimental/chat-connectors`). */
data class ChatConnectors(
    val connectors: List<ChatConnector> = emptyList(),
    /** Above this many tokens the chat looks its tools up, and looking up costs [finding] instead. */
    val most: Int = 0,
    val finding: Int = 0,
)

/** One connector a Chat chat can turn on. */
data class ChatConnector(
    /** The connector's name on the computer, which a switch sends. */
    val server: String,
    val name: String,
    /** What it does, in the computer's words. */
    val does: String? = null,
    val connected: Boolean = false,
    val on: Boolean = false,
    /** What it adds to every answer, in tokens. */
    val tokens: Int = 0,
)

/** What the connectors that are on add to every answer, in tokens. */
fun costOf(chat: ChatConnectors): Int {
    val sum = chat.connectors.sumOf { if (it.on && it.connected) it.tokens else 0 }
    return if (sum > chat.most) chat.finding else sum
}

/** The same list with one connector turned on or off, shown before the computer has answered. */
fun turned(chat: ChatConnectors, server: String, on: Boolean): ChatConnectors =
    chat.copy(connectors = chat.connectors.map { if (it.server == server) it.copy(on = on) else it })

/** A number a person takes in at once: 293 is about 290, 1,239 about 1,200. */
fun about(tokens: Int): Int {
    val step = if (tokens >= 1000) 100 else 10
    return maxOf(step, Math.round(tokens.toFloat() / step) * step)
}
