package ai.opencode.feature.session.state

import ai.opencode.feature.session.state.AgentState.Name
import ai.opencode.feature.session.state.AgentState.Reason
import ai.opencode.server.model.PushedSign
import ai.opencode.server.model.ReportedState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant

class AgentStateTests {
    private fun state(
        name: String?, reason: String? = null, until: Double? = null,
        waits: Boolean = false, runs: Boolean = false, pushed: PushedSign? = null, speaks: Boolean = true,
    ) = AgentState.of(waits, runs, name?.let { ReportedState(it, reason, until) }, pushed, speaks, now = Instant.ofEpochMilli(100_000))

    @Test fun whatIsNotKnownIsNeverGuessed() {
        assertNull("An older computer says nothing about any session", state(null, speaks = false))
        assertEquals(AgentState(Name.Unknown), state(null))
        assertNull(state(null)!!.symbol)
        assertEquals(AgentState(Name.Unknown), state("something-new"))
        assertEquals(AgentState(Name.BrokeOff), state("broke-off", "something-new"))
    }

    @Test fun anOpenQuestionComesFirstThenTheRunThenTheComputersWord() {
        assertEquals(AgentState(Name.NeedsYou), state("done", waits = true, runs = true))
        assertEquals(AgentState(Name.Works), state("done", runs = true))
        assertEquals(AgentState(Name.Done), state("done"))
        assertEquals(AgentState(Name.NeedsYou, Reason.SignIn), state("needs-you", "sign-in"))
    }

    @Test fun aPullRequestMakesDoneMoreExactAndNothingElse() {
        assertEquals(AgentState(Name.PullRequestOpen), state("done", pushed = PushedSign.Open))
        assertEquals(AgentState(Name.Merged), state(null, pushed = PushedSign.Merged, speaks = false))
        assertEquals(AgentState(Name.Merged), state("done", pushed = PushedSign.Live))
        assertEquals(AgentState(Name.Done), state("done", pushed = PushedSign.Pushed))
        assertEquals(AgentState(Name.BrokeOff, Reason.Credit), state("broke-off", "credit", pushed = PushedSign.Open))
    }

    @Test fun aRunThatWaitsForItsLimitWaitsUntilThen() {
        assertEquals(Name.Sleeps, state("sleeps", "limit", until = 200_000.0, runs = true)?.name)
        assertEquals(Name.Works, state("sleeps", "limit", until = 50_000.0, runs = true)?.name)
        assertEquals(AgentState(Name.Sleeps, Reason.Timer, Instant.ofEpochMilli(5)), state("sleeps", "timer", until = 5.0))
    }
}
