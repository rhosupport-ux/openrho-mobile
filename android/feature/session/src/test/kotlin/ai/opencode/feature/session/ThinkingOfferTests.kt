package ai.opencode.feature.session

import ai.opencode.core.dependencies.UuidClient
import ai.opencode.core.testing.eventually
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.LockIsolated
import ai.opencode.feature.session.SessionTestSupport.append
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.feature.session.SessionTestSupport.testSession
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.model.OpenCodeModel
import ai.opencode.server.model.OpenCodeModelRef
import ai.opencode.server.model.OpenCodeThinkingAsk
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ThinkingOfferTests {
    private val model = OpenCodeModel(modelID = "m", providerID = "p", name = "M", variants = listOf("low", "medium", "high"), defaultVariant = "medium")
    private fun state(h: SessionTestSupport.Harness, variant: String? = null) =
        h.makeState(session = testSession().copy(model = OpenCodeModelRef("m", "p", variant)), isRunning = true).copy(models = listOf(model))

    @Test
    fun aLongThoughtIsAskedAboutOnceAndGoesOn() = sessionTest { h ->
        val store = h.store(state(h)) { this[OpenCodeClient] = this[OpenCodeClient].copy(takesThinkingAsks = { true }) }
        store.exhaustive = false
        store.send(Action.ThinkingRanLong("r1")) { it.copy(thinkingOffer = ThinkingOffer("r1", canThinkLess = true)) }
        store.send(Action.ThinkingAskTapped("r1", null)) { it.copy(thinkingOffer = ThinkingOffer("r1", canThinkLess = true, isAnswered = true)) }
        // The row came back on screen.
        store.send(Action.ThinkingRanLong("r1"))
        assertTrue(store.state.thinkingOffer?.isAnswered == true)
        store.send(Action.ThinkingRanLong("r2")) { it.copy(thinkingOffer = ThinkingOffer("r2", canThinkLess = true)) }
    }

    @Test
    fun anOlderOpenRhoIsNeverAskedForItWouldJustStop() = sessionTest { h ->
        val store = h.store(state(h)) { this[OpenCodeClient] = this[OpenCodeClient].copy(takesThinkingAsks = { false }) }
        store.exhaustive = false
        store.send(Action.ThinkingRanLong("r1"))
        assertNull(store.state.thinkingOffer)
    }

    @Test
    fun theLowestLevelOffersNoLess() = sessionTest { h ->
        assertFalse(state(h, "low").canThinkLess)
        assertTrue(state(h, "high").canThinkLess)
        assertTrue(state(h, "default").canThinkLess)
        assertFalse(state(h).copy(models = listOf(model.copy(defaultVariant = null))).canThinkLess)
        assertFalse(state(h).copy(models = emptyList()).canThinkLess)
    }

    @Test
    fun anAskIsSentOnceAndComesBackWhenItFails() = sessionTest { h ->
        val asked = LockIsolated(emptyList<OpenCodeThinkingAsk>())
        val answer = kotlinx.coroutines.CompletableDeferred<Unit>()
        val store = h.store(state(h)) {
            this[UuidClient] = UuidClient.incrementing()
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                takesThinkingAsks = { true },
                askThinking = { _, _, ask -> asked.append(ask); answer.await(); throw OpenCodeClientError(message = "The server returned HTTP 503.", statusCode = 503) },
            )
        }
        store.exhaustive = false
        store.send(Action.ThinkingRanLong("r1"))
        store.send(Action.ThinkingAskTapped("r1", OpenCodeThinkingAsk.Answer))
        store.send(Action.ThinkingAskTapped("r1", OpenCodeThinkingAsk.Answer))
        assertTrue(eventually { asked.value == listOf(OpenCodeThinkingAsk.Answer) })
        answer.complete(Unit)
        store.receive(Action.ThinkingAskFailed("ses_1", "r1"))
        assertEquals(listOf(OpenCodeThinkingAsk.Answer), asked.value)
        assertEquals(ThinkingOffer("r1", canThinkLess = true), store.state.thinkingOffer)
    }
}
