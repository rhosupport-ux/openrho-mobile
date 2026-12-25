package ai.opencode.feature.drawer

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.store.StoreOf
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.drawer.HomeFeature.Action
import ai.opencode.feature.drawer.HomeFeatureTestSupport.client
import ai.opencode.feature.drawer.HomeFeatureTestSupport.homeTest
import ai.opencode.feature.drawer.list.DrawerSelection
import ai.opencode.feature.drawer.list.selectionActions
import ai.opencode.feature.composer.PendingPrompt
import ai.opencode.feature.session.SessionFeature
import ai.opencode.feature.session.isDraft
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.OpenCodeHomeSnapshot
import ai.opencode.server.model.OpenCodeSession
import java.time.Instant
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.flowOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * A computer that lets in only single chats: what starts, forks, archives or deletes one is out of
 * sight, and a chat that is let in opens at once.
 */
class OnlyChatsTests {
    @get:Rule val isolation = TestIsolationRule()

    private val studio = OpenCodeServer(url = "https://relay.test/v1/machines/m1/c", username = "", password = "")

    private fun chat(id: String, at: Long = 1) =
        OpenCodeSession(id = id, serverTitle = id, projectID = "p", directory = "/w", updatedAt = Instant.ofEpochSecond(at))

    private fun snapshot(chats: List<OpenCodeSession>, onlyChats: Boolean? = true) =
        OpenCodeHomeSnapshot(projects = emptyList(), sessions = chats, activeSessionIDs = emptySet(), onlyChats = onlyChats)

    @Test
    fun theNewestChatOpensInsteadOfANewOne() = homeTest { h ->
        val state = h.state { HomeFeature.State(studio, snapshot(listOf(chat("ses_old"), chat("ses_new", at = 9)))) }
        assertTrue(state.onlyChats)
        assertEquals("ses_new", state.sessionDetail?.session?.id)
        val whole = h.state { HomeFeature.State(studio, snapshot(listOf(chat("ses_old")), onlyChats = null)) }
        assertFalse(whole.onlyChats)
        assertEquals(true, whole.sessionDetail?.isDraft)
    }

    @Test
    fun anUntouchedDraftGivesWayWhenTheComputerSaysOnlyChats() = homeTest { h ->
        val state = h.state { HomeFeature.State(studio, snapshot(emptyList(), onlyChats = null)) }
        assertEquals(true, state.sessionDetail?.isDraft)
        val store = h.store(state) {
            this[Clock] = TestClock()
            this[OpenCodeClient] = client { copy(transcript = { _, _, _ -> awaitCancellation() }) }
        }
        store.exhaustive = false
        store.send(Action.SnapshotRefreshed(snapshot(listOf(chat("ses_a")))))
        store.receive(Action.SessionTapped("ses_a"))
        assertTrue(store.state.onlyChats)
        // A list that couldn't say keeps what is known; the whole computer lets go.
        store.send(Action.SnapshotRefreshed(snapshot(listOf(chat("ses_a")), onlyChats = null)))
        assertTrue(store.state.onlyChats)
        store.send(Action.SnapshotRefreshed(snapshot(listOf(chat("ses_a")), onlyChats = false)))
        assertFalse(store.state.onlyChats)
        h.skipInFlightEffects()
    }

    @Test
    fun nothingStartsArchivesOrDeletesAChat() = homeTest { h ->
        val state = h.state { HomeFeature.State(studio, snapshot(listOf(chat("ses_a")))) }
        val store = h.store(state)
        store.exhaustive = false
        store.send(Action.NewSessionTapped)
        assertEquals("ses_a", store.state.sessionDetail?.session?.id)
        store.send(Action.DeleteSessionTapped("ses_a"))
        assertNull(store.state.pendingDeletion)

        fun titles(of: HomeFeature.State): List<String> {
            val view = object : StoreOf<HomeFeature.State, Action> {
                override val state = of
                override val states = flowOf(of)
                override fun send(action: Action) = Unit
            }
            val selection = DrawerSelection().also { it.toggle("ses_a") }
            return h.state { selectionActions(view, selection, pins = true) }.first.map { it.title }
        }
        assertEquals(3, titles(state.copy(onlyChats = false)).size)
        assertEquals(1, titles(state).size)
        assertTrue(state.sessionListContext(chat("ses_a")).onlyChats)
        h.skipInFlightEffects()
    }

    /** `/remote-control off` for this chat: its messages are refused, not lost. */
    @Test
    fun aMessageToAChatNoLongerLetInSaysSo() = homeTest { h ->
        val store = h.sessionStore(h.state { SessionFeature.State.session(server = studio, session = chat("ses_a")) })
        store.exhaustive = false
        store.send(
            SessionFeature.Action.PromptFailed(
                sessionID = "ses_a",
                error = OpenCodeClientError(OpenCodeClientError.NOT_FROM_AWAY_MESSAGE, statusCode = 403, refusal = "machine_scope"),
                pending = PendingPrompt(messageID = "msg_1", text = "Ship it", attachments = emptyList(), requestEpoch = 1),
            ),
        )
        assertEquals(listOf("This chat is no longer on your phone."), store.state.failedSends.map { it.reason })
        h.skipInFlightEffects()
    }
}
