package ai.opencode.server.model

import ai.opencode.server.internal.WireJson
import ai.opencode.server.internal.obj
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement

/**
 * Something a session's agent chose to show its person (`metadata.forYou`, written by the server's
 * `for_you` tool). It is text to read, never an action to run: an answer is an ordinary message to
 * the session, which takes the card down on the server.
 */
@Serializable
data class ForYouCard(
    val id: String,
    val sessionID: String,
    /** When the agent put it up, in epoch milliseconds. */
    val time: Double = 0.0,
    val title: String,
    val text: String? = null,
    /** Whether the agent waits for an answer. Such a card has no Done. */
    val asks: Boolean = false,
    /** The first is the agent's own pick. */
    val choices: List<Choice> = emptyList(),
    val files: List<File> = emptyList(),
    val page: String? = null,
) {
    @Serializable data class Choice(val label: String, val detail: String? = null)
    @Serializable data class File(val path: String, val mime: String)

    /** What stands under the title, as the transcript draws a reply: its words, then what there is to see. */
    val markdown: String
        get() = buildList {
            text?.trim()?.takeIf { it.isNotEmpty() }?.let(::add)
            for (file in files) add("![${file.path.substringAfterLast('/').replace("]", "")}](<${file.path}>)")
            page?.let { add("<$it>") }
        }.joinToString("\n\n")

    companion object {
        /** The key in a session's metadata. */
        const val metadataKey = "forYou"

        /** Null for a card this app can't read, or one a fork or subagent only inherited with its parent's metadata. */
        internal fun read(metadata: JsonElement, sessionID: String): ForYouCard? =
            runCatching { WireJson.decodeFromJsonElement(serializer(), metadata.obj().getValue(metadataKey)) }.getOrNull()
                ?.takeIf { it.sessionID == sessionID }

        internal fun encoded(card: ForYouCard): JsonElement = WireJson.encodeToJsonElement(serializer(), card)
    }
}
