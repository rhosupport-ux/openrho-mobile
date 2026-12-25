package ai.opencode.feature.drawer

import ai.opencode.core.sharing.SessionListGrouping
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.drawer.icons.OpenCodeProjectLookup
import ai.opencode.feature.drawer.icons.resolved
import ai.opencode.feature.drawer.list.DrawerListInputs
import ai.opencode.feature.drawer.list.DrawerListItem
import ai.opencode.feature.drawer.list.DrawerListModel
import ai.opencode.feature.drawer.list.DrawerOtherServer
import ai.opencode.feature.drawer.list.DrawerSessionListOptions
import ai.opencode.feature.drawer.list.DrawerListSection
import ai.opencode.feature.session.SessionFeature
import ai.opencode.feature.session.chatRefusalMessage
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.THIS_PHONE_URL
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.chat.CHAT_AGENT
import ai.opencode.server.chat.ChatSide
import ai.opencode.server.chat.chatFolder
import ai.opencode.server.model.OpenCodeAutocompleteAgent
import ai.opencode.server.model.OpenCodeHomeSnapshot
import ai.opencode.server.model.OpenCodeProject
import ai.opencode.server.model.OpenCodeSession
import java.time.Instant
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class ChatSidesTests {
    @get:Rule val isolation = TestIsolationRule()

    private val server = OpenCodeServer(url = "http://localhost:9", username = "", password = "")
    private val other = OpenCodeServer(url = "http://localhost:10", username = "", password = "")
    private val homeFolder = "/home/me"

    private fun session(
        id: String,
        agent: String?,
        updated: Long = 10,
        parentID: String? = null,
        directory: String = homeFolder,
        title: String = id,
    ) = OpenCodeSession(
        id = id,
        serverTitle = title,
        projectID = "p",
        directory = directory,
        updatedAt = Instant.ofEpochSecond(updated),
        parentID = parentID,
        agent = agent,
    )

    private fun home(
        sessions: List<OpenCodeSession>,
        knowsChat: Boolean? = true,
        side: ChatSide? = null,
        loaded: Boolean = true,
        defaultDirectory: String? = homeFolder,
        connected: Boolean = true,
    ): HomeFeature.State {
        var state = HomeFeature.State(
            server,
            OpenCodeHomeSnapshot(projects = emptyList(), sessions = sessions, activeSessionIDs = emptySet()),
            loaded,
        )
        state = state.copy(
            chatSide = side,
            defaultDirectory = defaultDirectory,
            connection = state.connection.copy(hasConnected = connected),
        )
        // The composer's agent list is what tells the drawer whether the computer knows chat.
        if (knowsChat != null) {
            val agents = if (knowsChat) {
                listOf(OpenCodeAutocompleteAgent(id = CHAT_AGENT, name = CHAT_AGENT, mode = "primary"))
            } else {
                emptyList()
            }
            state = state.copy(sessionDetail = state.sessionDetail?.let { detail ->
                detail.copy(agentSelection = detail.agentSelection.copy(primaryAgents = agents))
            })
        }
        return state
    }

    private fun build(
        state: HomeFeature.State,
        sessionList: DrawerSessionListOptions? = null,
        now: Instant = Instant.ofEpochSecond(100),
    ) = DrawerListModel.build(
        state = state,
        inputs = DrawerListInputs(
            selectedSessionID = null,
            reducedMotion = false,
            increasedContrast = false,
            sessionList = sessionList,
            chatSide = if (state.chatSides.size > 1) state.activeChatSide else null,
        ),
        liftedID = null,
        now = now,
        timestamp = { _, _ -> "" },
        project = { listed, projects -> if (sessionList == null) null else OpenCodeProject.resolved(listed, projects) },
    )

    private fun DrawerListModel.ids(): List<String> =
        sections.values.flatten().mapNotNull { (it as? DrawerListItem.Session)?.id }

    @Test
    fun anOldComputerShowsNoTabsAndKeepsTodaysList() {
        val state = home(listOf(session("a", "build"), session("c", null)), knowsChat = false, side = ChatSide.Chat)
        assertEquals(listOf(ChatSide.Code), state.chatSides)
        assertEquals(ChatSide.Code, state.activeChatSide)
        assertEquals(listOf("a", "c"), state.visibleSessions.map { it.id }.sorted())
        val (_, draft) = state.makeNewChatDraft(reason = "test")
        assertNull(draft.chatSide)
        assertNull(draft.chatHome)
    }

    /** A chat opened just now has not read the agent list yet: the tabs stay, and go only on another computer. */
    @Test
    fun theTabsStayWhileAnOpenedChatReadsItsAgents() {
        val state = home(listOf(session("a", "build")), knowsChat = false).copy(chatAgentServer = server.persistenceID)
        assertEquals(listOf(ChatSide.Chat, ChatSide.Code), state.chatSides)
        assertEquals(listOf(ChatSide.Code), state.copy(chatAgentServer = other.persistenceID).chatSides)
    }

    /** A chat opened at launch has no agent chip, and the Chat side shows none: the computer is asked on connect. */
    @Test
    fun theComputersOwnListShowsTheTabsWhileNoChatReadsOne() {
        val agents = listOf("build", CHAT_AGENT).map { OpenCodeAutocompleteAgent(id = it, name = it, mode = "primary") }
        val state = home(listOf(session("a", "build")), knowsChat = false)
        assertEquals(listOf(ChatSide.Code), state.notingComputerAgents(agents, other.persistenceID).chatSides)
        val known = state.notingComputerAgents(agents, server.persistenceID)
        assertEquals(listOf(ChatSide.Chat, ChatSide.Code), known.chatSides)
        assertEquals(known, known.notingComputerAgents(emptyList(), server.persistenceID))
        assertEquals(listOf(ChatSide.Code), known.notingComputerAgents(agents.take(1), server.persistenceID).chatSides)
    }

    @Test
    fun eachSideListsOnlyItsOwnChats() {
        val state = home(listOf(session("a", "build"), session("b", "chat"), session("c", null)), side = ChatSide.Chat)
        assertEquals(listOf(ChatSide.Chat, ChatSide.Code), state.chatSides)
        assertEquals(listOf("b"), state.visibleSessions.map { it.id })
        val code = state.copy(chatSide = ChatSide.Code)
        assertEquals(listOf("a", "c"), code.visibleSessions.map { it.id }.sorted())
    }

    @Test
    fun pinnedOpenGroupedAndSearchedChatsStayInsideTheSide() {
        val chat = session("chat1", CHAT_AGENT, updated = 30)
        val code = session("code1", "build", updated = 20)
        val hiddenCode = session("code2", "plan", updated = 10)
        val state = home(listOf(chat, code, hiddenCode), side = ChatSide.Chat)
        val pinnedKeys = listOf("${server.persistenceID}|chat1", "${server.persistenceID}|code1")
        val openKeys = listOf("${server.persistenceID}|code1", "${server.persistenceID}|chat1")
        val model = build(
            state.copy(
                pinnedSessionKeys = pinnedKeys,
                openSessionKeys = openKeys,
                sessionPages = SessionPages(search = SessionSearch(query = "chat", results = listOf(chat, code))),
                search = "chat",
            ),
        )
        assertEquals(listOf("chat1"), model.ids())

        val grouped = build(
            state.copy(
                sessionPages = SessionPages(),
                search = "",
                pinnedSessionKeys = pinnedKeys,
                openSessionKeys = openKeys,
            ),
            sessionList = DrawerSessionListOptions(
                showsOpen = true,
                grouping = SessionListGrouping.Computer,
                otherServers = listOf(
                    DrawerOtherServer(
                        other,
                        OpenCodeHomeSnapshot(
                            projects = emptyList(),
                            sessions = listOf(session("remoteChat", CHAT_AGENT), session("remoteCode", "build")),
                            activeSessionIDs = emptySet(),
                        ),
                    ),
                ),
            ),
        )
        assertEquals(listOf("chat1", "remoteChat"), grouped.ids())
    }

    @Test
    fun theFirstLookHasFourCases() {
        val codeChat = home(listOf(session("a", "build")), side = null)
        assertEquals(ChatSide.Code, codeChat.firstLookChatSide)
        assertEquals(ChatSide.Code, codeChat.activeChatSide)

        val onlyChat = home(listOf(session("b", "chat")), side = null)
        assertEquals(ChatSide.Chat, onlyChat.firstLookChatSide)

        val notRead = home(listOf(session("a", "build")), side = null, loaded = false)
        assertNull("Not read: no choice", notRead.firstLookChatSide)
        assertEquals(ChatSide.Code, notRead.activeChatSide)

        val unreachable = home(listOf(session("a", "build")), side = null, connected = false)
        assertNull("Unreachable: no choice", unreachable.firstLookChatSide)
    }

    @Test
    fun newChatFollowsTheSideThatStandsOpen() {
        val state = home(listOf(session("a", "build")), side = ChatSide.Chat)
        val (_, chatDraft) = state.makeNewChatDraft(reason = "test")
        assertEquals(ChatSide.Chat, chatDraft.chatSide)
        assertEquals(homeFolder, chatDraft.chatHome)
        assertNull("No folder rows", chatDraft.draftProject)

        val (_, codeDraft) = state.copy(chatSide = ChatSide.Code).makeNewChatDraft(reason = "test")
        assertNull(codeDraft.chatSide)
        assertNull(codeDraft.chatHome)
    }

    @Test
    fun aProjectInsteadOfAHomeFolderOffersNoChatNewChat() {
        val state = home(listOf(session("a", "build")), side = ChatSide.Chat, defaultDirectory = "/home/me/code")
        assertNull(state.chatHomeFolder)
        val (_, draft) = state.makeNewChatDraft(reason = "test")
        assertNull(draft.chatSide)
    }

    @Test
    fun aChatOpenedFromAnywhereMovesTheSide() {
        val state = home(listOf(session("a", "build"), session("b", "chat")), side = ChatSide.Code)
        assertEquals(ChatSide.Chat, state.chatSideAfterOpening(session("b", "chat")))
        assertEquals(ChatSide.Code, state.chatSideAfterOpening(session("a", "build")))
        assertEquals("A helper's chat follows its parent", ChatSide.Chat, state.chatSideAfterOpening(session("c", "build", parentID = "b")))
        assertNull("An old computer keeps its side", state.copy(sessionDetail = null).copy(sessions = listOf(session("a", "build"))).chatSideAfterOpening(session("a", "build")))
    }

    @Test
    fun thisPhoneChatsStandOnTheChatSideWhenTheTabsAreThere() {
        val phone = OpenCodeServer(url = THIS_PHONE_URL, username = "", password = "")
        val local = session("local", null)
        val state = home(listOf(local), side = ChatSide.Chat).withServer(phone)
        assertEquals(ChatSide.Chat, state.sideOfSession(local))
        assertEquals(listOf("local"), build(state).ids())
        val detail = state.sessionDetail
        val withoutTabs = if (detail == null) state else state.copy(sessionDetail = detail.copy(agentSelection = detail.agentSelection.copy(primaryAgents = emptyList())))
        assertEquals(listOf("local"), withoutTabs.visibleSessions.map { it.id })
    }

    @Test
    fun theRefusalFromAnOlderComputerSaysWhatToDo() {
        val refused = OpenCodeClientError("Forbidden", statusCode = 403, refusal = "machine_scope")
        assertEquals(
            "This computer doesn’t take new chats from away. Start it there, or update OpenRho on it.",
            chatRefusalMessage(refused),
        )
        assertNull(chatRefusalMessage(OpenCodeClientError("Forbidden", statusCode = 403)))
    }
}
