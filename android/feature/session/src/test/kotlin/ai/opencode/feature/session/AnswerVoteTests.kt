// OpenRho origin: new test file for the thumbs under an answer.
package ai.opencode.feature.session

import ai.opencode.core.sharing.AnswerVote
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.PresentationAction
import ai.opencode.feature.session.AnswerVoteFeature.Action as Sheet
import ai.opencode.feature.session.AnswerVoteFeature.Sending
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.Harness
import ai.opencode.feature.session.SessionTestSupport.LockIsolated
import ai.opencode.feature.session.SessionTestSupport.append
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.feature.session.SessionTestSupport.testSession
import ai.opencode.feature.transcript.TranscriptAction
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.model.OpenCodeDelivery
import ai.opencode.server.model.OpenCodeModelRef
import ai.opencode.server.rhobear.AnswerNote
import ai.opencode.server.rhobear.RhobearAccount
import ai.opencode.server.rhobear.RhobearAccountClient
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.delay
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AnswerVoteTests {
    private val model = AnswerVoteFeature.Model("glm-5.3", "GLM 5.3")
    private val open = AnswerVoteFeature.State(answer = "Paris.\nIt is in France.", model = model)

    private fun vote(vote: AnswerVote, texts: List<String> = listOf("Paris.", "It is in France.")): Action =
        SessionTranscriptView.sessionAction(TranscriptAction.VoteTapped("msg_2", texts, vote))!!

    private fun Harness.answeredBy(provider: String) =
        makeState().let { it.copy(session = it.session?.copy(model = OpenCodeModelRef(id = "glm-5.3", providerID = provider))) }

    private fun WireFixture.sent() = requests.map { it.json().toString() }

    @Test fun aThumbUpStaysAndTheSameThumbTakesItBack() = sessionTest { h ->
        WireFixture { Reply.Json(200, "{}") }.use { cloud ->
            val store = h.store(h.answeredBy(AnswerNote.PROVIDER)) { this[RhobearAccountClient] = RhobearAccountClient(baseURL = cloud.url) }
            fun votes() = store.withDependencies { shared(SharedKeys.answerVotes).value }
            store.withDependencies { shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount("session")) }
            store.send(vote(AnswerVote.Up))
            assertEquals(mapOf("msg_2" to AnswerVote.Up), votes())
            assertNull("up asks nothing", store.state.answerVote)
            store.finish()
            store.send(vote(AnswerVote.Up))
            assertEquals(emptyMap<String, AnswerVote>(), votes())
            store.finish()
            assertEquals(listOf("""{"model":"glm-5.3","thumb":"up"}""", """{"model":"glm-5.3","thumb":null}"""), cloud.sent())
        }
    }

    @Test fun aThumbDownAsksWhyEachTimeAndCountsOnce() = sessionTest { h ->
        WireFixture { Reply.Json(200, "{}") }.use { cloud ->
            val store = h.store(h.answeredBy(AnswerNote.PROVIDER)) { this[RhobearAccountClient] = RhobearAccountClient(baseURL = cloud.url) }
            store.exhaustive = false
            store.withDependencies { shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount("session")) }
            store.send(vote(AnswerVote.Down))
            assertEquals("Paris.\n\nIt is in France.", store.state.answerVote?.answer)
            assertEquals("glm-5.3", store.state.answerVote?.model?.id)
            assertTrue(store.state.presentsOverSession)
            store.send(Action.AnswerVoteSheet(PresentationAction.Dismiss))
            assertNull(store.state.answerVote)
            store.send(vote(AnswerVote.Down))
            assertTrue(store.state.answerVote != null)
            assertEquals(mapOf("msg_2" to AnswerVote.Down), store.withDependencies { shared(SharedKeys.answerVotes).value })
            store.finish()
            assertEquals(listOf("""{"model":"glm-5.3","thumb":"down"}"""), cloud.sent())
        }
    }

    @Test fun anotherMakersModelOrNoAccountSendsNothing() = sessionTest { h ->
        WireFixture { Reply.Json(200, "{}") }.use { cloud ->
            for ((provider, account) in listOf("anthropic" to RhobearAccount("session"), AnswerNote.PROVIDER to null)) {
                val store = h.store(h.answeredBy(provider)) { this[RhobearAccountClient] = RhobearAccountClient(baseURL = cloud.url) }
                store.exhaustive = false
                store.withDependencies { shared(ServerSharedKeys.rhobearAccount).set(account) }
                store.send(vote(AnswerVote.Down))
                assertNull(provider, store.state.answerVote?.model)
                assertFalse(store.state.answerVote!!.canSend)
                store.finish()
            }
            assertEquals(emptyList<String>(), cloud.sent())
        }
    }

    @Test fun anEmptyReplyTakesNoThumb() = sessionTest { h ->
        val store = h.store(h.makeState())
        store.send(vote(AnswerVote.Down, listOf(" ")))
        assertEquals(emptyMap<String, AnswerVote>(), store.withDependencies { shared(SharedKeys.answerVotes).value })
        store.finish()
    }

    @Test fun theAnswerGoesAlongOnlyWhenSwitchedOnAndAFailureKeepsTheWords() = sessionTest { h ->
        val answers = LockIsolated(0)
        WireFixture { answers.update { it + 1 }; if (answers.value == 1) Reply.Json(503, "{}") else Reply.Json(200, "{}") }.use { cloud ->
            val store = h.store(open, { AnswerVoteFeature() }) { this[RhobearAccountClient] = RhobearAccountClient(baseURL = cloud.url) }
            store.withDependencies { shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount("session")) }
            store.send(Sheet.SendTapped)
            store.send(Sheet.ReasonChanged("Wrong city.")) { it.copy(reason = "Wrong city.") }
            store.send(Sheet.SendTapped) { it.copy(sending = Sending.Underway) }
            store.receive(Sheet.SendFinished(false)) { it.copy(sending = Sending.Failed) }
            store.send(Sheet.IncludeChanged(true)) { it.copy(includesAnswer = true) }
            store.send(Sheet.SendTapped) { it.copy(sending = Sending.Underway) }
            store.receive(Sheet.SendFinished(true)) { it.copy(sending = Sending.Sent) }
            store.send(Sheet.SendTapped)
            store.finish()
            assertEquals(
                listOf(
                    """{"model":"glm-5.3","kind":"feedback","text":"Wrong city."}""",
                    """{"model":"glm-5.3","kind":"feedback","text":"Wrong city.\n\nThe answer:\nParis.\nIt is in France."}""",
                ),
                cloud.sent(),
            )
        }
    }

    @Test fun anAnswerTooLongToSendIsLeftOut() {
        val long = open.copy(answer = "a".repeat(AnswerNote.LIMIT), reason = "Wrong.", includesAnswer = true)
        assertFalse(long.answerFits)
        assertEquals("Wrong.", long.note)
    }

    @Test fun tryAgainAsksTheChatAndWaitsForARun() = sessionTest { h ->
        val sent = LockIsolated(listOf<Pair<String, OpenCodeDelivery>>())
        val store = h.store(h.makeState().copy(answerVote = open.copy(reason = "Wrong city."))) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                sendPrompt = { _, _, text, _, _, _, delivery -> sent.append(text to delivery) },
                waitForIdle = { _, _ -> },
                transcript = { _, _, _ -> emptyList() },
                getSession = { _, _ -> testSession() },
            )
        }
        store.exhaustive = false
        store.send(Action.AnswerVoteSheet(PresentationAction.Presented(Sheet.TryAgainTapped)))
        assertNull(store.state.answerVote)
        for (turn in 1..200) if (sent.value.isEmpty()) delay(10)
        h.skipInFlightEffects()
        assertEquals(listOf("Please try that answer again.\n\n> Paris.\n\nWrong city." to OpenCodeDelivery.Queue), sent.value)
    }
}
