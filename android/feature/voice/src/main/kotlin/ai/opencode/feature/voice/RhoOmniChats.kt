// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.server.OpenCodeClientError
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** What Rho asked to do to a chat, waiting for the person's tap; [place] is the chat's title, or the folder of a new one. */
data class RhoOmniAsk(val callID: String, val name: String, val arguments: JsonObject, val place: String, val message: String?)

/**
 * What Rho can do with the person's chats while they talk. The hands are the delegator's own tools
 * ([VoiceDelegatorWorkspace]); this only puts Rho's words into theirs and back, so a chat is found,
 * read and written to in one place whichever voice asks.
 */
object RhoOmniChats {
    /** What this app offers when it opens a call; the room's method is `rhobear.` before the name. */
    val methods = listOf("chats.list", "chats.read", "chats.send", "chats.start", "chats.open", "chats.stop")

    /** An answer may be 15 KB: older messages and chats go first, never the newest. */
    const val ANSWER_LIMIT = 14_000

    /** Rho waits 12 seconds. */
    const val ANSWER_SECONDS = 11

    /** Rho's answer while the card is up: his twelve seconds don't wait for a thumb. */
    const val BUSY = "Another request is still waiting for their tap. Ask again after they answer."
    const val WAITING = "{\"status\":\"waiting_for_confirmation\",\"note\":\"Nothing is sent or stopped yet. The phone shows them the chat and the exact words; they have to tap the button.\"}"

    /**
     * Nothing is sent, started with words or stopped on Rho's word alone, so no text he read can do it
     * either: what the phone shows first, or null when [name] changes nothing. What [run] then gets is
     * what was shown.
     *
     * @throws OpenCodeClientError when the chat or the folder isn't there.
     */
    suspend fun askFirst(
        callID: String,
        name: String,
        arguments: JsonObject,
        directory: String,
        tool: suspend (name: String, arguments: JsonObject) -> String,
    ): RhoOmniAsk? {
        suspend fun use(name: String, vararg pairs: Pair<String, String>): JsonElement {
            val answer = VoiceWireJson.parseToJsonElement(tool(name, JsonObject(pairs.associate { it.first to JsonPrimitive(it.second) })))
            (answer as? JsonObject)?.get("error")?.stringValue?.let { throw OpenCodeClientError(it) }
            return answer
        }
        fun need(key: String): String = arguments[key]?.stringValue?.takeIf { it.isNotBlank() } ?: throw OpenCodeClientError("“$key” is missing.")
        suspend fun title(): String {
            val id = need("chat")
            return (use("read_session", "session_id" to id) as? JsonObject)?.get("title")?.stringValue?.takeIf { it.isNotBlank() } ?: id
        }
        return when (name) {
            "chats.send" -> need("message").let { RhoOmniAsk(callID, name, arguments, title(), it) }
            "chats.stop" -> RhoOmniAsk(callID, name, arguments, title(), null)
            "chats.start" -> arguments["message"]?.stringValue?.trim()?.ifEmpty { null }?.let { message ->
                val folder = folder(arguments["folder"]?.stringValue?.trim()?.ifEmpty { null }, directory) { use("list_projects") }
                val shown = folder.split('/', '\\').lastOrNull(String::isNotEmpty) ?: folder
                RhoOmniAsk(callID, name, JsonObject(arguments + ("folder" to JsonPrimitive(folder))), shown, message)
            }
            else -> null
        }
    }

    /** @throws OpenCodeClientError with the tool's own reason. */
    suspend fun run(name: String, arguments: JsonObject, directory: String, tool: suspend (name: String, arguments: JsonObject) -> String): String {
        suspend fun use(name: String, vararg pairs: Pair<String, String?>): JsonElement {
            val values = pairs.mapNotNull { (key, value) -> value?.let { key to JsonPrimitive(it) } }.toMap()
            val answer = VoiceWireJson.parseToJsonElement(tool(name, JsonObject(values)))
            (answer as? JsonObject)?.get("error")?.stringValue?.let { throw OpenCodeClientError(it) }
            return answer
        }
        fun need(key: String): String = arguments[key]?.stringValue?.takeIf { it.isNotBlank() } ?: throw OpenCodeClientError("“$key” is missing.")
        val answer: JsonElement = when (name) {
            "chats.list" -> {
                val search = arguments["search"]?.stringValue?.trim()?.ifEmpty { null }
                val rows = if (search != null) use("search_sessions", "query" to search) else use("list_sessions")
                fit((rows as? JsonArray).orEmpty().mapNotNull { it as? JsonObject }.map(::chat), dropFirst = false)
            }
            "chats.read" -> {
                val read = use("read_session", "session_id" to need("chat")) as? JsonObject
                fit((read?.get("messages") as? JsonArray).orEmpty().mapNotNull { it.stringValue }.map(::message), dropFirst = true)
            }
            "chats.send" -> use("send_message", "session_id" to need("chat"), "text" to need("message")).also(::sent)
            "chats.start" -> {
                val folder = folder(arguments["folder"]?.stringValue?.trim()?.ifEmpty { null }, directory) { use("list_projects") }
                val made = use("create_session", "directory" to folder, "text" to arguments["message"]?.stringValue?.trim()?.ifEmpty { null }) as? JsonObject
                JsonObject(
                    mapOf(
                        "id" to (made?.get("created") ?: throw OpenCodeClientError("The chat wasn’t created.")),
                        "title" to (made["title"] ?: JsonPrimitive("")),
                        "folder" to (made["project"] ?: JsonPrimitive("")),
                    ) + listOfNotNull(made["send_error"]?.let { "message_not_sent" to it }),
                )
            }
            "chats.stop" -> use("interrupt_session", "session_id" to need("chat"))
            "chats.open" -> { use("open_session", "session_id" to need("chat")); JsonObject(emptyMap()) }
            else -> throw OpenCodeClientError("Unknown request $name.")
        }
        return answer.toString()
    }

    /** The reason in an answer that is a failure, for the room to raise as one. */
    fun problem(output: String): String? {
        val answer = runCatching { VoiceWireJson.parseToJsonElement(output) }.getOrElse { return output.ifBlank { "No answer." } }
        return (answer as? JsonObject)?.get("error")?.stringValue
    }

    fun failure(message: String): String = JsonObject(mapOf("error" to JsonPrimitive(message))).toString()

    /** What goes to Rho when a chat answered: 12 KB of the text at most. */
    fun answered(command: RhoOmniCommand.ChatAnswered): String {
        var text = command.text
        while (text.encodeToByteArray().size > 12_000) text = text.take(text.length * 9 / 10)
        return JsonObject(mapOf("chat" to JsonPrimitive(command.chat), "title" to JsonPrimitive(command.title), "text" to JsonPrimitive(text))).toString()
    }

    /** A chat that waits for the person says so before anything else about it. */
    private fun chat(row: JsonObject): JsonObject = JsonObject(
        buildMap {
            put("id", row["id"] ?: JsonPrimitive(""))
            put("title", row["title"] ?: JsonPrimitive(""))
            val asks = (row["needs_input"] as? JsonPrimitive)?.content == "true"
            val works = (row["working"] as? JsonPrimitive)?.content == "true"
            put("state", JsonPrimitive(if (asks) "asks" else if (works) "working" else "finished"))
            row["project"]?.let { put("folder", it) }
            if ((row["on_screen"] as? JsonPrimitive)?.content == "true") put("on_screen", JsonPrimitive(true))
            if ((row["unread"] as? JsonPrimitive)?.content == "true") put("unread", JsonPrimitive(true))
        },
    )

    private fun message(line: String): JsonObject {
        val mine = line.startsWith("user: ")
        return JsonObject(mapOf("from" to JsonPrimitive(if (mine) "you" else "agent"), "text" to JsonPrimitive(line.substringAfter(": "))))
    }

    /** Held back by an open question, the message isn't in the chat: Rho must not say it is. */
    private fun sent(answer: JsonElement) {
        val result = answer as? JsonObject ?: return
        if (result["sent_to"] == null) throw OpenCodeClientError("Not sent: the chat is waiting for an answer to its own question first.")
    }

    private fun fit(rows: List<JsonObject>, dropFirst: Boolean): JsonArray {
        var kept = rows
        while (kept.size > 1 && JsonArray(kept).toString().encodeToByteArray().size > ANSWER_LIMIT) {
            kept = if (dropFirst) kept.drop(1) else kept.dropLast(1)
        }
        return JsonArray(kept)
    }

    /** A folder said by name is one of the computer's projects; no folder is the one in front. */
    private suspend fun folder(said: String?, current: String, projects: suspend () -> JsonElement): String {
        if (said == null) return current
        if (said.startsWith("/") || Regex("^[A-Za-z]:[\\\\/]").containsMatchIn(said)) return said
        val known = (projects() as? JsonArray).orEmpty().mapNotNull { it as? JsonObject }
        val match = known.filter { it["name"]?.stringValue.equals(said, ignoreCase = true) }.ifEmpty {
            known.filter { it["name"]?.stringValue?.contains(said, ignoreCase = true) == true }
        }
        // Two of one name: which one is the person's to say.
        if (match.size > 1) {
            // Told apart by the folder around each, never by a path.
            val which = match.mapNotNull { it["directory"]?.stringValue }.joinToString(", ") { it.split('/', '\\').filter(String::isNotEmpty).takeLast(2).reversed().joinToString(" in ") }
            throw OpenCodeClientError("More than one folder is called $said: $which.")
        }
        return match.singleOrNull()?.get("directory")?.stringValue
            ?: throw OpenCodeClientError("No folder called $said. There are: " + known.mapNotNull { it["name"]?.stringValue }.take(10).joinToString(", "))
    }
}
