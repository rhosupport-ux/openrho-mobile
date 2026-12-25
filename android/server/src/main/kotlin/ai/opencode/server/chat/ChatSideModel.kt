package ai.opencode.server.chat

import ai.opencode.server.model.OpenCodeProject
import java.time.LocalDate

/**
 * The two sides of the app: Chat, the plain chat side, and Code, the side that builds things.
 * Ported from the desktop's chat-side-model.ts, with the desktop's folder rule.
 */
enum class ChatSide(val rawValue: String) {
    Chat("chat"),
    Code("code"),
    ;

    companion object {
        fun of(raw: String?): ChatSide? = entries.firstOrNull { it.rawValue == raw }
    }
}

/** The agent every chat of the Chat side runs with. No other side uses it. */
const val CHAT_AGENT = "chat"

/** The side a chat belongs to, from the agent that runs it. A chat with no agent is Code. */
fun sideOf(agent: String?): ChatSide = if (agent == CHAT_AGENT) ChatSide.Chat else ChatSide.Code

/** The side the first look lands on: Code when there is a chat that is not a Chat chat, else Chat. */
fun firstSide(hasCodeChat: Boolean): ChatSide = if (hasCodeChat) ChatSide.Code else ChatSide.Chat

/** The sides a computer has: Chat and Code when it knows the chat agent, Code alone when it does not. */
fun sidesOf(knowsChat: Boolean): List<ChatSide> =
    if (knowsChat) listOf(ChatSide.Chat, ChatSide.Code) else listOf(ChatSide.Code)

/**
 * Where a Chat chat keeps its folder: `<home>/OpenRho/Chats/<YYYY-MM-DD>-<8 letters or digits>`, joined the way the
 * home path is written, so a Windows path keeps its backslashes.
 */
fun chatFolder(home: String, day: LocalDate, id: String): String {
    val separator = if ('\\' in home) "\\" else "/"
    return listOf(home.trimEnd('/', '\\'), "OpenRho", "Chats", chatName(day, id)).joinToString(separator)
}

/** The folder's own name: the day it started and eight letters or digits, so it sorts by day and never repeats. */
fun chatName(day: LocalDate, id: String): String = "$day-${eight(id)}"

private fun eight(id: String): String {
    val kept = id.lowercase().filter { it in 'a'..'z' || it in '0'..'9' }
    return kept.padEnd(8, '0').take(8)
}

/** Whether a folder is a person's home folder or the computer's root, as the desktop reads it. */
fun isHomeFolder(directory: String): Boolean = OpenCodeProject.folder(directory, emptyList()).isHomeFolder

/** The folder a Chat chat can start in, or null when the computer's default folder is a project instead of a home folder. */
fun chatHome(directory: String?): String? = directory?.takeIf(::isHomeFolder)
