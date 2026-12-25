package ai.opencode.feature.drawer

import ai.opencode.feature.session.SessionFeature
import ai.opencode.feature.session.primaryAgents
import ai.opencode.server.chat.CHAT_AGENT
import ai.opencode.server.chat.ChatSide
import ai.opencode.server.chat.chatHome
import ai.opencode.server.chat.firstSide
import ai.opencode.server.chat.sideOf
import ai.opencode.server.chat.sidesOf
import ai.opencode.server.isThisPhone
import ai.opencode.server.model.OpenCodeAutocompleteAgent
import ai.opencode.server.model.OpenCodeSession

/*
 * Chat beside Code on the phones: which side a chat is on, which sides the computer has, the side the
 * first look lands on, and the draft New Chat opens. The desktop's chat-side-model.ts holds the same
 * rules; `ChatSideModel.kt` in :server holds the pure part.
 */

/**
 * The sides the computer in use has: Chat and Code when it lists the chat agent, Code alone when it does not. The
 * open composer's agents are the list read already; a chat session's own agent says it too.
 */
val HomeFeature.State.chatSides: List<ChatSide>
    get() = sidesOf(
        knowsChat = sessionDetail?.primaryAgents.orEmpty().any { it.id == CHAT_AGENT } ||
            chatAgentServer == server.persistenceID ||
            sessions.any { it.agent == CHAT_AGENT },
    )

/** The list the computer gave on connect, for when no chat has read one. An answer of the computer before says nothing. */
internal fun HomeFeature.State.notingComputerAgents(agents: List<OpenCodeAutocompleteAgent>, serverID: String): HomeFeature.State {
    if (serverID != server.persistenceID || agents.isEmpty()) return this
    return copy(chatAgentServer = if (agents.any { it.id == CHAT_AGENT }) serverID else null)
}

/** Whether the list holds a root chat that is not a Chat chat. */
val HomeFeature.State.hasCodeChat: Boolean
    get() = sessions.any { it.parentID == null && sideOfSession(it) == ChatSide.Code }

/** The side the first look chooses, or null while the list is not read or the computer is out of reach. */
val HomeFeature.State.firstLookChatSide: ChatSide?
    get() {
        if (ChatSide.Chat !in chatSides || !snapshotLoaded || !hasConnected) return null
        return firstSide(hasCodeChat)
    }

/** The side the drawer shows: the chosen one, else the first look, else Code as the app always was. */
val HomeFeature.State.activeChatSide: ChatSide
    get() = if (ChatSide.Chat !in chatSides) ChatSide.Code else chatSide ?: firstLookChatSide ?: ChatSide.Code

/** The home folder a Chat chat can start under; null when the computer's default folder is a project instead. */
val HomeFeature.State.chatHomeFolder: String?
    get() = chatHome(defaultDirectory) ?: projects.firstOrNull { it.isHomeFolder }?.directory?.let(::chatHome)

/** The side a chat is on. A helper's chat is where its parent is; This phone's chats stand in Chat while the tabs are there. */
fun HomeFeature.State.sideOfSession(session: OpenCodeSession): ChatSide {
    if (server.isThisPhone) return ChatSide.Chat
    var current = session
    val seen = HashSet<String>()
    while (true) {
        if (!seen.add(current.id)) return sideOf(current.agent)
        val parent = current.parentID?.let { id -> sessions.firstOrNull { it.id == id } } ?: return sideOf(current.agent)
        current = parent
    }
}

/** The side a chat opened now moves the drawer to, or null on a computer without the chat agent. */
fun HomeFeature.State.chatSideAfterOpening(session: OpenCodeSession): ChatSide? {
    val side = sideOfSession(session)
    // A chat the computer runs with the chat agent proves it knows it.
    if (side == ChatSide.Chat) return ChatSide.Chat
    return if (ChatSide.Chat in chatSides) side else null
}

/**
 * The draft New Chat opens: on the Chat side in the home folder, with no folder to pick and the chat agent; on Code as
 * today. A Chat side whose home folder is not a home folder starts no chat rather than guessing.
 */
fun HomeFeature.State.makeNewChatDraft(
    reason: String,
    directory: String? = null,
): Pair<HomeFeature.State, SessionFeature.State> {
    val home = chatHomeFolder
    if (ChatSide.Chat in chatSides && activeChatSide == ChatSide.Chat) {
        if (home != null) return makeDraft(directory = null, reason = reason, chatSide = ChatSide.Chat, chatHome = home)
        // No home folder to start a chat under: today's Code draft, and the drawer says Code.
        val (s, draft) = makeDraft(directory = directory, reason = reason)
        return s.copy(chatSide = ChatSide.Code) to draft
    }
    return makeDraft(directory = directory, reason = reason)
}

/** `sessionDetail = makeNewChatDraft(…).second`. */
fun HomeFeature.State.openingNewChat(reason: String, directory: String? = null): HomeFeature.State {
    val (s, draft) = makeNewChatDraft(reason, directory)
    return s.copy(sessionDetail = draft)
}
