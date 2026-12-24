package ai.opencode.feature.session

import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.receive
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.model.PushedBranch
import ai.opencode.server.model.PushedWork
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SessionFeaturePushedTests {
    private fun work(at: Double = 1.0, id: String = "ses_1") = PushedWork(
        PushedWork.Access.Ready,
        listOf(PushedBranch(id, "shop", "fix-login", "main", 4, 120, 8, "https://github.com/x", null, isLive = false, site = null, at = at)),
    )

    @Test
    fun theCardComesOnceTheAgentStoppedAndStaysAwayWhenClosed() = sessionTest { harness ->
        val session = SessionTestSupport.testSession(id = "ses_1")
        val store = harness.store(harness.makeState(session = session)) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(pushedWork = { _, _ -> work() })
        }
        store.exhaustive = false
        store.send(Action.PushedWorkRequested)
        store.receive({ it is Action.PushedWorkLoaded }, "pushedWorkLoaded")
        assertEquals(work(), store.state.shownPushedWork)
        store.send(Action.PushedCardClosed)
        assertNull(store.state.shownPushedWork)
        store.send(Action.PushedWorkLoaded("ses_1", work(at = 2.0)))
        assertEquals(work(at = 2.0), store.state.shownPushedWork)
    }

    @Test
    fun anotherChatsAnswerIsNeverShown() = sessionTest { harness ->
        val store = harness.store(harness.makeState(session = SessionTestSupport.testSession(id = "ses_1")))
        store.exhaustive = false
        store.send(Action.PushedWorkLoaded("ses_2", work(id = "ses_2")))
        assertNull(store.state.pushedWork)
        store.send(Action.PushedWorkLoaded("ses_1", work(id = "ses_2")))
        assertNull(store.state.shownPushedWork)
    }
}
