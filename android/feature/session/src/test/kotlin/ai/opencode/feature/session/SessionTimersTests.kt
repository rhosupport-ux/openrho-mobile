// OpenRho origin: new file, iOS `SessionTimersTests.swift`.
package ai.opencode.feature.session

import ai.opencode.core.store.TestStore
import ai.opencode.feature.session.SessionSheetFeature.Action
import ai.opencode.feature.session.SessionSheetFeature.State
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.live.SessionTimersClient
import ai.opencode.server.model.SessionTimer
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SessionTimersTests {
    private val server = OpenCodeServer(url = "http://localhost:9", username = "", password = "")
    private fun timer(id: String, status: String = "active") = SessionTimer(id, "Mail", SessionTimer.Trigger("every", every = "5 minutes"), status)
    private val sent = mutableListOf<String>()

    private fun client(now: List<SessionTimer>?, refusal: OpenCodeClientError? = null) = SessionTimersClient(
        list = { _, sessionID -> sent += "list $sessionID"; now },
        setPaused = { _, id, paused -> sent += "${if (paused) "pause" else "resume"} $id"; refusal?.let { throw it } },
        delete = { _, id -> sent += "delete $id" },
    )

    private fun check(timers: List<SessionTimer>, client: SessionTimersClient, body: suspend TestStore<State, Action>.() -> Unit) = SessionTestSupport.sessionTest {
        val store = TestStore(State(server, "ses_1", timers = timers), SessionSheetFeature(), this) { this[SessionTimersClient] = client }
        store.body()
        store.finish()
    }

    @Test fun theSheetAsksForItsOwnSessionsTimers() = check(emptyList(), client(listOf(timer("aut_1")))) {
        send(Action.TimersRequested)
        receive(Action.TimersLoaded(listOf(timer("aut_1")))) { it.copy(timers = listOf(timer("aut_1"))) }
        assertEquals(listOf("list ses_1"), sent)
    }

    @Test fun aComputerThatDoesNotSayTakesNothingAway() = check(listOf(timer("aut_1")), client(null)) {
        send(Action.TimersRequested)
        receive(Action.TimersLoaded(null))
    }

    @Test fun pauseAndDeleteShowAtOnceAndThenWhatTheComputerHas() = check(listOf(timer("aut_1"), timer("aut_2")), client(listOf(timer("aut_2")))) {
        send(Action.TimerPauseTapped(timer("aut_1"))) { it.copy(timers = listOf(timer("aut_1", "paused"), timer("aut_2"))) }
        receive(Action.TimersLoaded(listOf(timer("aut_2")))) { it.copy(timers = listOf(timer("aut_2"))) }
        send(Action.TimerDeleteTapped(timer("aut_2"))) { it.copy(timers = emptyList()) }
        receive(Action.TimersLoaded(listOf(timer("aut_2")))) { it.copy(timers = listOf(timer("aut_2"))) }
        assertEquals(listOf("pause aut_1", "list ses_1", "delete aut_2", "list ses_1"), sent)
    }

    @Test fun aRefusedChangeIsUndone() {
        val refusal = OpenCodeClientError("Off")
        check(listOf(timer("aut_1")), client(listOf(timer("aut_1")), refusal)) {
            exhaustive = false
            send(Action.TimerPauseTapped(timer("aut_1")))
            receive(Action.TimerFailed(refusal))
            assertEquals("Off", state.failure?.message)
            receive(Action.TimersLoaded(listOf(timer("aut_1"))))
            assertEquals(listOf(timer("aut_1")), state.timers)
        }
    }

    @Test fun theComputersAnswerIsReadAndAnOldComputerHasNone() = runBlocking {
        val wire = """{"data":[{"id":"aut_1","name":"Mail","projectID":"p","directory":"/w","trigger":{"type":"every","every":"5 minutes"},"tz":"UTC","action":{"type":"shell","command":"ls"},"status":"active","nextDueAt":1798128000000,"runCount":3,"lastOutcome":"failed","time":{"created":1,"updated":2}},{"id":"aut_2","name":"Over","trigger":{"type":"at","at":"in 1 minutes"},"status":"done"}]}"""
        var answer: Reply = Reply.Json(200, wire)
        WireFixture { answer }.use { computer ->
            val here = OpenCodeServer(url = computer.url, username = "", password = "")
            val timers = SessionTimersClient.liveValue.list(here, "ses_1").orEmpty()
            assertEquals(listOf("aut_1"), timers.map { it.id })
            assertEquals(1_798_128_000L, timers.single().next?.epochSecond)
            assertTrue(timers.single().lastRunFailed)
            answer = Reply.Json(404, "{}")
            assertNull(SessionTimersClient.liveValue.list(here, "ses_1"))
        }
    }
}
