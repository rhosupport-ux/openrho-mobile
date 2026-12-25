package ai.opencode.feature.session

import ai.opencode.core.strings.localized
import ai.opencode.core.ui.ThisDevice
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.cancellable
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.chat.CHAT_AGENT
import ai.opencode.server.chat.ChatSide
import ai.opencode.server.model.ChatConnectors
import ai.opencode.server.model.OpenCodeSession
import ai.opencode.server.model.turned
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionFeature.State

/*
 * Chat beside Code: the side a screen is on, the Chat side's connectors in its + menu, and the one
 * place a new session is created with its side's agent.
 */

/** The Chat side's connectors for one chat, and the choices a chat keeps before its first message. */
data class ChatConnectorsState(
    val read: ChatConnectors? = null,
    val isLoading: Boolean = false,
    /** The computer refused the read or has no such route: the + menu shows no Connectors. */
    val hidden: Boolean = false,
    /** Connectors turned on before the first message, in the order they were chosen. */
    val draft: List<String> = emptyList(),
    /** A connector whose setting failed, by the computer's name for it. */
    val failed: String? = null,
)

val State.isChatSide: Boolean get() = chatSide == ChatSide.Chat

/** Whether the + menu offers Connectors: a Chat chat, on a computer that answered. */
val State.chatConnectorsVisible: Boolean get() = isChatSide && !chatConnectors.hidden

/** The connectors the menu shows: the computer's list, with a new chat's choices turned on. */
val State.chatConnectorsShown: ChatConnectors?
    get() {
        val read = chatConnectors.read ?: return null
        if (session != null) return read
        return chatConnectors.draft.fold(read) { list, server -> turned(list, server, true) }
    }

/** The choices a new chat keeps: turned on, a connector joins the end; turned off, it leaves. */
internal fun chatConnectorDraft(current: List<String>, server: String, on: Boolean): List<String> =
    if (on) current.filterNot { it == server } + server else current - server

/** The line an older computer's refusal shows, or null for every other failure. */
fun chatRefusalMessage(error: OpenCodeClientError): String? =
    if (error.refusal == "machine_scope") localized(R.string.session_chat_needs_newer) else null

/** The computer no longer lets this chat in: refused, not gone. */
val chatNotOnThisDeviceMessage: String get() = localized(R.string.session_chat_not_on_this_device, ThisDevice.name)

/** Creates a session with its side's agent, or as today when there is none. */
internal suspend fun OpenCodeClient.createTabsSession(
    server: OpenCodeServer,
    directory: String,
    id: String?,
    agent: String?,
): OpenCodeSession =
    if (agent == null) createSession(server, directory, id)
    else createSessionAsAgent?.invoke(server, directory, id, agent) ?: createSession(server, directory, id)

internal fun SessionFeature.reduceChatConnectors(state: State, action: Action): Reduced<State, Action>? = when (action) {
    Action.ChatConnectorsRequested -> {
        if (!state.isChatSide || state.chatConnectors.isLoading || state.chatConnectors.hidden) {
            Reduced(state)
        } else {
            val server = state.server
            val directory = state.effectiveDirectory
            val sessionID = state.session?.id
            val client = openCodeClient
            Reduced(
                state.copy(chatConnectors = state.chatConnectors.copy(isLoading = true)),
                Effect.run<Action> { send ->
                    try {
                        send(Action.ChatConnectorsResponse(Result.success(client.chatConnectors(server, directory, sessionID))))
                    } catch (error: OpenCodeClientError) {
                        send(Action.ChatConnectorsResponse(Result.failure(error)))
                    }
                }.cancellable(SessionFeature.CancelID.ChatConnectors, cancelInFlight = true),
            )
        }
    }

    is Action.ChatConnectorsResponse -> {
        val read = action.result.getOrNull()
        if (read != null) {
            Reduced(state.copy(chatConnectors = state.chatConnectors.copy(read = read, isLoading = false, hidden = false)))
        } else {
            Reduced(state.copy(chatConnectors = state.chatConnectors.copy(read = null, isLoading = false, hidden = true)))
        }
    }

    is Action.ChatConnectorToggled -> {
        if (!state.isChatSide) {
            Reduced(state)
        } else if (state.session == null) {
            val next = chatConnectorDraft(state.chatConnectors.draft, action.server, action.on)
            Reduced(state.copy(chatConnectors = state.chatConnectors.copy(draft = next, failed = null)))
        } else {
            val before = state.chatConnectors.read ?: return Reduced(state)
            val server = state.server
            val directory = state.effectiveDirectory
            val sessionID = state.session.id
            val client = openCodeClient
            // Turned off since a message failed: its retry doesn't turn it on again, nor after a restart.
            val trims = !action.on && state.failedSends.any { action.server in it.pending.connectors }
            val failedSends = if (!trims) state.failedSends else state.failedSends.map { it.copy(pending = it.pending.copy(connectors = it.pending.connectors - action.server)) }
            if (trims) failedSends.forEach { undeliveredPrompts.keep(it.pending, it.reason, server.persistenceID, sessionID) }
            Reduced(
                state.copy(
                    chatConnectors = state.chatConnectors.copy(read = turned(before, action.server, action.on), failed = null),
                    failedSends = failedSends,
                ),
                Effect.run<Action> { send ->
                    try {
                        client.setChatConnector(server, directory, sessionID, action.server, action.on)
                        send(Action.ChatConnectorSet(action.server, action.on, null))
                    } catch (error: OpenCodeClientError) {
                        send(Action.ChatConnectorSet(action.server, action.on, error))
                    }
                }.cancellable(SessionFeature.CancelID.ChatConnector(action.server), cancelInFlight = true),
            )
        }
    }

    is Action.ChatConnectorSet -> {
        if (action.error == null) {
            Reduced(state.copy(chatConnectors = state.chatConnectors.copy(failed = null)))
        } else {
            val read = state.chatConnectors.read
            val reverted = read?.let { turned(it, action.server, !action.on) }
            Reduced(state.copy(chatConnectors = state.chatConnectors.copy(read = reverted ?: read, failed = action.server)))
        }
    }

    else -> null
}

/** The Chat folder a new session is made in, once its ID is known; null for Code. */
fun State.chatSessionFolder(sessionID: String, day: java.time.LocalDate): String? =
    if (!isChatSide) null
    else chatHome?.let { ai.opencode.server.chat.chatFolder(it, day, sessionID) }

/** The agent a new session on this screen is created with: the chat agent on the Chat side, else null as today. */
val State.newSessionAgent: String? get() = if (isChatSide) CHAT_AGENT else null
