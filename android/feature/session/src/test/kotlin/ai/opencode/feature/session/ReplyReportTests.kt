// OpenRho origin: new test file for Report This Reply.
package ai.opencode.feature.session

import ai.opencode.core.store.PresentationAction
import ai.opencode.feature.session.ReplyReportFeature.Action as Report
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.LockIsolated
import ai.opencode.feature.session.SessionTestSupport.append
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.feature.transcript.TranscriptAction
import ai.opencode.server.model.OpenCodeModelRef
import ai.opencode.server.model.OpenCodeTranscriptItem
import ai.opencode.server.rhobear.ReplyReport
import ai.opencode.server.rhobear.ReplyReportClient
import ai.opencode.server.rhobear.RhobearAccountError
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ReplyReportTests {
    private val open = ReplyReportFeature.State(reply = "A rude reply.", model = "GLM 5.3 Flash")

    @Test fun theReplysButtonOpensAReportOfTheWholeReplyAndNothingIsSentYet() = sessionTest { h ->
        val sent = LockIsolated(listOf<ReplyReport>())
        val store = h.store(h.makeState()) { this[ReplyReportClient] = ReplyReportClient { sent.append(it); "RB-1" } }
        store.send(TranscriptBridge.report("msg_2", listOf("First.", "Second."))) {
            it.copy(replyReport = ReplyReportFeature.State(reply = "First.\n\nSecond.", model = it.modelName("msg_2")))
        }
        assertNull(store.state.replyReport?.reason)
        assertTrue(store.state.presentsOverSession)
        assertEquals(emptyList<ReplyReport>(), sent.value)
        store.send(Action.ReplyReport(PresentationAction.Dismiss)) { it.copy(replyReport = null) }
        store.finish()
    }

    @Test fun theModelNamedIsTheOneThatWroteTheReply() = sessionTest { h ->
        val old = OpenCodeModelRef(id = "model-old", providerID = "p")
        val new = OpenCodeModelRef(id = "model-new", providerID = "p")
        val next = OpenCodeModelRef(id = "model-next", providerID = "p")
        val state = h.makeState().let { state ->
            state.copy(
                session = state.session?.copy(model = new),
                items = listOf(
                    OpenCodeTranscriptItem.AssistantMarkdown("msg_1", "Old answer"),
                    OpenCodeTranscriptItem.ModelSwitch("msg_2", model = new, previous = old),
                    OpenCodeTranscriptItem.AssistantMarkdown("msg_3", "New answer"),
                ),
                currentModel = next,
                pendingModel = next,
            )
        }
        fun name(ref: OpenCodeModelRef) = state.modelPicker.copy(currentModel = ref).currentModelName
        assertEquals(name(old), state.modelName("msg_1"))
        assertEquals("not the one picked for the next message", name(new), state.modelName("msg_3"))
        assertNull("unknown is not guessed", state.copy(session = state.session?.copy(model = null)).modelName("msg_3"))
        assertEquals(3, setOf(name(old), name(new), name(next)).size)
    }

    @Test fun aPreviewThatAnswersNoTapHasNoReportButton() = sessionTest { h ->
        val state = h.makeState()
        fun offers(live: Boolean) = SessionTranscriptView.projection(state, SessionTranscriptView.ProjectionCache(), SessionScrollEdgeBridge(), offersReport = live)
            .configuration.offersReport
        assertTrue(offers(live = true))
        assertFalse(offers(live = false))
    }

    @Test fun aReportNeedsAReasonThenSendsWhatIsShown() = sessionTest { h ->
        val sent = LockIsolated(listOf<ReplyReport>())
        val store = h.store(open, { ReplyReportFeature() }) { this[ReplyReportClient] = ReplyReportClient { sent.append(it); "RB-1" } }
        store.send(Report.SendTapped)
        assertEquals("no reason yet", emptyList<ReplyReport>(), sent.value)
        store.send(Report.ReasonPicked(ReplyReport.Reason.Hate)) { it.copy(reason = ReplyReport.Reason.Hate) }
        store.send(Report.NoteChanged("It insulted me.")) { it.copy(note = "It insulted me.") }
        store.send(Report.SendTapped) { it.copy(isSending = true) }
        store.receive(Report.Sent("RB-1")) { it.copy(isSending = false, reference = "RB-1") }
        assertEquals(ReplyReport(ReplyReport.Reason.Hate, "A rude reply.", "GLM 5.3 Flash", "It insulted me."), sent.value.single())
        store.send(Report.SendTapped)
        assertEquals("sent once", 1, sent.value.size)
        store.finish()
    }

    @Test fun aFailedReportSaysSoKeepsTheWordsAndCanBeSentAgain() = sessionTest { h ->
        val answers = LockIsolated(0)
        val store = h.store(open.copy(reason = ReplyReport.Reason.Dangerous, note = "Mine."), { ReplyReportFeature() }) {
            this[ReplyReportClient] = ReplyReportClient {
                answers.update { it + 1 }
                if (answers.value == 1) throw RhobearAccountError("network", 0) else "RB-2"
            }
        }
        store.send(Report.SendTapped) { it.copy(isSending = true) }
        store.receive(Report.SendFailed) { it.copy(isSending = false, failed = true) }
        assertEquals("Mine.", store.state.note)
        assertTrue(store.state.canSend)
        store.send(Report.SendTapped) { it.copy(isSending = true, failed = false) }
        store.receive(Report.Sent("RB-2")) { it.copy(isSending = false, reference = "RB-2") }
        assertFalse(store.state.canSend)
        store.finish()
    }

    @Test fun aSentReportArrivesEvenWhenItsSheetGoesAway() = sessionTest { h ->
        val started = CompletableDeferred<Unit>()
        val answer = CompletableDeferred<String>()
        val arrived = LockIsolated(listOf<String>())
        val sheet = open.copy(reason = ReplyReport.Reason.Hate)
        val store = h.store(h.makeState().copy(replyReport = sheet)) {
            this[ReplyReportClient] = ReplyReportClient {
                started.complete(Unit)
                answer.await().also { arrived.append(it) }
            }
        }
        store.send(Action.ReplyReport(PresentationAction.Presented(Report.SendTapped))) { it.copy(replyReport = sheet.copy(isSending = true)) }
        started.await()
        store.send(Action.ReplyReport(PresentationAction.Dismiss)) { it.copy(replyReport = null) }
        answer.complete("RB-3")
        store.finish()
        assertEquals(listOf("RB-3"), arrived.value)
    }

    @Test fun anEmptyReplyOpensNothingAndWhatIsBeingSentCannotChange() = sessionTest { h ->
        val session = h.store(h.makeState())
        session.send(TranscriptBridge.report("msg_1", emptyList()))
        session.send(TranscriptBridge.report("msg_1", listOf(" ", "")))
        assertNull(session.state.replyReport)
        session.finish()

        val long = h.store(open, { ReplyReportFeature() })
        long.send(Report.NoteChanged("n".repeat(600))) { it.copy(note = "n".repeat(ReplyReport.NOTE_LIMIT)) }
        long.finish()
        val sending = h.store(open.copy(reason = ReplyReport.Reason.Hate, isSending = true), { ReplyReportFeature() })
        sending.send(Report.NoteChanged("Other."))
        sending.send(Report.ReasonPicked(ReplyReport.Reason.SomethingElse))
        sending.finish()
    }

    /** The transcript's action as the session takes it. */
    private object TranscriptBridge {
        fun report(replyID: String, texts: List<String>): Action = SessionTranscriptView.sessionAction(TranscriptAction.ReportTapped(replyID, texts))!!
    }
}
