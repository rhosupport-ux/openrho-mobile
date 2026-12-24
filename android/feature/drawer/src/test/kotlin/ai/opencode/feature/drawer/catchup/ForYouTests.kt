package ai.opencode.feature.drawer.catchup

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.ImmediateClock
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.drawer.HomeFeature
import ai.opencode.feature.drawer.HomeFeature.Action
import ai.opencode.feature.drawer.catchUpCardKind
import ai.opencode.feature.drawer.catchUpSessions
import ai.opencode.feature.session.shownForYou
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeServerEvent
import ai.opencode.server.model.ForYouCard
import ai.opencode.server.model.OpenCodeHomeSnapshot
import ai.opencode.server.model.OpenCodeModelCatalog
import ai.opencode.server.model.OpenCodePendingRequests
import ai.opencode.server.model.OpenCodeSession
import ai.opencode.server.model.OpenCodeSessionFamily
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.time.Instant
import java.util.Collections

/** iOS `ForYouTests`: the cards agents put up, and Catch Up as their feed (OpenRho 2.6). */
class ForYouTests {
    @get:Rule val isolation = TestIsolationRule()

    private val server = OpenCodeServer(url = "http://localhost:9", username = "", password = "")

    private data class Update(val sessionID: String, val cardID: String, val restored: ForYouCard?)

    private fun card(id: String, session: String, asks: Boolean = false) = ForYouCard(
        id = id, sessionID = session, title = "Something to see", text = "The thing itself.", asks = asks,
        choices = if (asks) listOf(ForYouCard.Choice("Ship it"), ForYouCard.Choice("Wait")) else emptyList(),
    )

    private fun session(id: String, updated: Long, forYou: ForYouCard? = null, unread: Boolean = true) = OpenCodeSession(
        id = id, serverTitle = id, projectID = "p", directory = "/project", updatedAt = Instant.ofEpochSecond(updated),
        idleMilliseconds = if (unread) 2_000 else 1_000, viewedMilliseconds = 1_000, forYou = forYou,
    )

    private fun snapshot(sessions: List<OpenCodeSession>) =
        OpenCodeHomeSnapshot(projects = emptyList(), sessions = sessions, activeSessionIDs = emptySet())

    private fun home(vararg sessions: OpenCodeSession, attention: Set<String> = emptySet(), offers: Boolean = true) =
        HomeFeature.State(server, snapshot(sessions.toList())).copy(attentionSessionIDs = attention, offersForYou = offers)

    private fun CoroutineScope.store(
        state: HomeFeature.State,
        updates: MutableList<Update> = Collections.synchronizedList(mutableListOf()),
    ): TestStore<HomeFeature.State, Action> {
        val sessions = state.sessions
        return TestStore(state, HomeFeature(), this) {
            this[Clock] = ImmediateClock()
            this[DateClient] = DateClient.constant(Instant.ofEpochSecond(100))
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                offersForYou = { state.offersForYou },
                updateForYou = { _, id, cardID, restored -> updates += Update(id, cardID, restored) },
                viewSession = { _, _, _ -> },
                getSession = { _, id -> sessions.firstOrNull { it.id == id } ?: session(id, 20) },
                transcript = { _, _, _ -> emptyList() },
                sessionFamily = { _, root -> OpenCodeSessionFamily(sessions = listOf(root), activeSessionIDs = emptySet()) },
                runningShells = { _, _ -> emptyList() },
                modelCatalog = { _, _ -> OpenCodeModelCatalog(models = emptyList(), defaultModel = null) },
                familyPendingRequests = { _, _, _ -> OpenCodePendingRequests(permissions = emptyList(), forms = emptyList()) },
                pendingInputs = { _, _ -> emptyList() },
                homeAttention = { _, _, _ -> state.attentionSessionIDs },
            )
        }.also { it.exhaustive = false }
    }

    @Test fun anOlderServerKeepsCatchUpAsItWas() = runTest {
        val store = store(home(
            session("showing", 10, card("card_1", "showing"), unread = false), session("unread", 5), offers = false,
        ))
        assertEquals(listOf("unread"), store.state.catchUpSessions.map { it.id })
        store.send(Action.catchUpTapped)
        assertEquals(CatchUpFeature.CardKind.Chat, store.state.catchUpCardKind)
        store.finish()
    }

    @Test fun onlyACardOrAWaitingSessionJoinsForYou() {
        val state = home(
            session("showing", 10, card("card_1", "showing")), session("waiting", 5, unread = false), session("finished", 40),
            attention = setOf("waiting"),
        )
        assertEquals(listOf("waiting", "showing"), state.catchUpSessions.map { it.id })
        // A question comes before something to look at, however new that is.
        val asked = home(session("showing", 10, card("card_1", "showing")), session("asking", 5, card("card_2", "asking", asks = true)))
        assertEquals(listOf("asking", "showing"), asked.catchUpSessions.map { it.id })
    }

    @Test fun aCardThatAsksCannotBeMarkedDone() = runTest {
        val updates = Collections.synchronizedList(mutableListOf<Update>())
        val store = store(home(session("asking", 10, card("card_1", "asking", asks = true))), updates)
        store.send(Action.catchUpTapped)
        assertEquals(CatchUpFeature.CardKind.Asks, store.state.catchUpCardKind)
        assertEquals("card_1", store.state.sessionDetail?.shownForYou?.id)
        store.send(Action.catchUpCardDismissed("asking", CatchUpFeature.Disposition.markRead))
        store.finish()
        assertTrue(updates.isEmpty())
        assertEquals(listOf("asking"), store.state.catchUpSessions.map { it.id })
    }

    @Test fun doneTakesTheCardDownAndUndoPutsItBack() = runTest {
        val updates = Collections.synchronizedList(mutableListOf<Update>())
        val shown = card("card_1", "showing")
        val store = store(home(session("showing", 10, shown)), updates)
        store.send(Action.catchUpTapped)
        assertEquals(CatchUpFeature.CardKind.Shows, store.state.catchUpCardKind)
        store.send(Action.catchUpCardDismissed("showing", CatchUpFeature.Disposition.markRead))
        store.finish()
        assertEquals(listOf(Update("showing", "card_1", null)), updates.toList())
        assertNull(store.state.sessions.first().forYou)

        store.send(Action.catchUpUndoTapped)
        store.finish()
        assertEquals(Update("showing", "card_1", shown), updates.last())
        assertEquals("card_1", store.state.sessionDetail?.shownForYou?.id)
    }

    @Test fun anAnsweredCardCannotBeUndoneAndNeedsNoServerCall() = runTest {
        val updates = Collections.synchronizedList(mutableListOf<Update>())
        val store = store(home(session("asking", 10, card("card_1", "asking", asks = true))), updates)
        store.send(Action.catchUpTapped)
        store.send(Action.catchUpCardDismissed("asking", CatchUpFeature.Disposition.answered))
        assertEquals(false, store.state.catchUp?.canUndo)
        store.send(Action.catchUpUndoTapped)
        assertEquals(emptyList<String>(), store.state.catchUp?.queue)
        store.finish()
        assertTrue(updates.isEmpty())
    }

    @Test fun aNewCardReplacesTheOpenOneInPlace() = runTest {
        val store = store(home(session("showing", 10, card("card_1", "showing"))))
        store.send(Action.catchUpTapped)
        store.send(Action.ServerEvent(OpenCodeServerEvent.ForYouChanged("showing", card("card_2", "showing"))))
        assertEquals("card_2", store.state.sessionDetail?.shownForYou?.id)
        store.finish()
    }

    @Test fun aHandledCardComesBackOnlyWhenItIsAnotherOne() = runTest {
        val first = card("card_1", "showing")
        val other = session("other", 5, card("card_9", "other"))
        val store = store(home(session("showing", 10, first), other))
        store.send(Action.catchUpTapped)
        store.send(Action.catchUpCardDismissed("showing", CatchUpFeature.Disposition.markRead))
        store.finish()
        assertEquals(listOf("other"), store.state.catchUp?.queue)

        store.send(Action.ServerEvent(OpenCodeServerEvent.ForYouChanged("showing", first)))
        assertFalse("showing" in store.state.catchUp!!.queue)
        store.send(Action.ServerEvent(OpenCodeServerEvent.ForYouChanged("showing", card("card_3", "showing"))))
        assertEquals(listOf("other", "showing"), store.state.catchUp?.queue)
        store.finish()
    }
}
