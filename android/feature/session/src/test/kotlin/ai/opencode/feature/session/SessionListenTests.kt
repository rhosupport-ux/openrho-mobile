// OpenRho origin: new test file for OpenRho's universal Listen (spec §13).
package ai.opencode.feature.session

import ai.opencode.core.haptics.HapticsClient
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.HapticsRecorder
import ai.opencode.feature.session.SessionTestSupport.LockIsolated
import ai.opencode.feature.session.SessionTestSupport.append
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.feature.session.SessionTestSupport.testServer
import ai.opencode.feature.transcript.R as TranscriptR
import ai.opencode.feature.transcript.ReplyListen
import ai.opencode.feature.transcript.ReplyListenState
import ai.opencode.feature.voice.ListenClient
import ai.opencode.feature.voice.ListenNote
import ai.opencode.feature.voice.ListenPlayback
import ai.opencode.feature.voice.VoiceSharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.feature.session.SessionTestSupport.settle
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Test

/** The session's Listen binding: the glyph toggles the controller, its playback lands in state. */
class SessionListenTests {
    private data class Toggle(val owner: String, val replyID: String, val texts: List<String>)

    private class FakeListen {
        val toggles = LockIsolated(listOf<Toggle>())
        val stops = LockIsolated(0)
        val bar = LockIsolated(listOf<String>())
        val playback = MutableStateFlow<ListenPlayback>(ListenPlayback.Idle)
        private var owner: String? = null
        val client = ListenClient(
            state = playback,
            toggle = { owner, replyID, texts ->
                this.owner = owner
                toggles.append(Toggle(owner, replyID, texts))
                playback.value = ListenPlayback.Loading(replyID)
            },
            stop = { owner ->
                if (this.owner == owner) {
                    this.owner = null
                    stops.update { it + 1 }
                }
            },
            move = { bar.append("move $it") },
            setSpeed = { bar.append("$it") },
        )
    }

    @Test fun theGlyphTogglesTheControllerForItsScreen() = sessionTest { h ->
        val listen = FakeListen()
        val haptics = HapticsRecorder()
        val store = h.store(h.makeState()) {
            this[ListenClient] = listen.client
            this[HapticsClient] = haptics.client
        }

        store.send(Action.ListenTapped("reply-1", listOf("First clause.", "Second clause.")))

        val toggle = listen.toggles.value.single()
        assertEquals(store.state.taskIdentity.toString(), toggle.owner)
        assertEquals("reply-1", toggle.replyID)
        assertEquals(listOf("First clause.", "Second clause."), toggle.texts)
        assertEquals(listOf("tap"), haptics.log.map { it.name })

        // The controller's playback mirrors into state for the rows.
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-1"))) {
            it.copy(listen = ListenPlayback.Loading("reply-1"))
        }
        listen.playback.value = ListenPlayback.Playing("reply-1")
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Playing("reply-1"))) {
            it.copy(listen = ListenPlayback.Playing("reply-1"))
        }
        listen.playback.value = ListenPlayback.Idle
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Idle)) {
            it.copy(listen = ListenPlayback.Idle)
        }
        assertEquals(ListenPlayback.Idle, store.state.listen)
        store.finish()
    }

    @Test fun thePlayBarJumpsAndItsSpeedIsKept() = sessionTest { h ->
        val listen = FakeListen()
        val store = h.store(h.makeState()) {
            this[ListenClient] = listen.client
            this[HapticsClient] = HapticsRecorder().client
        }
        store.exhaustive = false
        store.send(Action.ListenMoved(-15))
        for (tap in 1..4) store.send(Action.ListenSpeedTapped)
        settle()
        assertEquals(setOf("move -15", "1.25", "1.5", "2.0", "1.0"), listen.bar.value.toSet())
        store.send(Action.ListenSpeedTapped)
        assertEquals("kept for the next reply", 1.25f, store.withDependencies { shared(VoiceSharedKeys.listenSpeed).value })
        store.finish()
    }

    @Test fun anEmptyReplyAndADraftNeverToggle() = sessionTest { h ->
        val listen = FakeListen()
        val haptics = HapticsRecorder()
        val store = h.store(h.makeState()) {
            this[ListenClient] = listen.client
            this[HapticsClient] = haptics.client
        }

        store.send(Action.ListenTapped("reply-1", emptyList()))
        assertEquals(emptyList<Toggle>(), listen.toggles.value)
        assertEquals(emptyList<String>(), haptics.log.map { it.name })

        val draft = h.store(h.state { SessionFeature.State.draft(server = testServer, draftProject = null, projects = emptyList()) }) {
            this[ListenClient] = listen.client
            this[HapticsClient] = haptics.client
        }
        draft.send(Action.ListenTapped("reply-1", listOf("A reply.")))
        assertEquals(emptyList<Toggle>(), listen.toggles.value)
        draft.finish()
        store.finish()
    }

    @Test fun aFinishedAnswerReadsItselfOnlyWithTheSwitchAndEndsWithTheNextQuestion() = sessionTest { h ->
        val listen = FakeListen()
        val store = h.store(h.makeState()) {
            this[ListenClient] = listen.client
            this[HapticsClient] = HapticsRecorder().client
        }
        store.exhaustive = false
        store.send(Action.AnswerFinished("reply-1", listOf("Done.")))
        assertEquals(emptyList<Toggle>(), listen.toggles.value)

        store.send(Action.ReadsAnswersAloudChanged(true))
        store.send(Action.AnswerFinished("reply-2", listOf("Done.")))
        assertEquals(listOf("reply-2"), listen.toggles.value.map { it.replyID })
        assertEquals("reply-2", store.state.readsItself)
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-2")))
        store.send(Action.AnswerBegan)
        assertEquals(1, listen.stops.value)
        assertEquals(null, store.state.readsItself)

        // One the person tapped goes on.
        store.send(Action.ListenTapped("reply-1", listOf("Done.")))
        store.send(Action.AnswerBegan)
        assertEquals(1, listen.stops.value)
        listen.playback.value = ListenPlayback.Idle
        store.finish()
    }

    @Test fun theRowsReadThePlaybackPerReply() = with(SessionTranscriptView) {
        assertEquals(emptyMap<String, ReplyListen>(), ListenPlayback.Idle.rowStates())
        assertEquals(mapOf("r1" to ReplyListen(ReplyListenState.Loading)), ListenPlayback.Loading("r1").rowStates())
        assertEquals(mapOf("r1" to ReplyListen(ReplyListenState.Playing)), ListenPlayback.Playing("r1").rowStates())
        assertEquals(mapOf("r1" to ReplyListen(ReplyListenState.Paused)), ListenPlayback.Paused("r1").rowStates())
        assertEquals(
            mapOf("r1" to ReplyListen(ReplyListenState.Failed, TranscriptR.string.transcript_listen_no_sound)),
            ListenPlayback.Failed("r1", ListenNote.NoSound).rowStates(),
        )
    }

    @Test fun leavingTheOwningSessionStopsListenAndCancelsItsCollector() = sessionTest { h ->
        val listen = FakeListen()
        val store = h.store(h.makeState().copy(isVisible = true)) {
            this[ListenClient] = listen.client
            this[HapticsClient] = HapticsRecorder().client
        }
        store.send(Action.ListenTapped("reply-1", listOf("A reply.")))
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-1"))) {
            it.copy(listen = ListenPlayback.Loading("reply-1"))
        }

        store.send(Action.VisibilityChanged(false)) {
            it.copy(isVisible = false, isLoading = false, listen = ListenPlayback.Idle, newMessagesBaseline = emptySet())
        }

        assertEquals(1, listen.stops.value)
        store.finish()
    }

    @Test fun leavingAnOldSessionDoesNotStopANewerSessionsListen() = sessionTest { h ->
        val listen = FakeListen()
        val oldStore = h.store(h.makeState().copy(isVisible = true)) {
            this[ListenClient] = listen.client
            this[HapticsClient] = HapticsRecorder().client
        }
        val newStore = h.store(h.makeState().copy(isVisible = true, visit = h.makeState().visit + 1)) {
            this[ListenClient] = listen.client
            this[HapticsClient] = HapticsRecorder().client
        }
        oldStore.send(Action.ListenTapped("reply-old", listOf("Old reply.")))
        oldStore.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-old"))) {
            it.copy(listen = ListenPlayback.Loading("reply-old"))
        }
        newStore.send(Action.ListenTapped("reply-new", listOf("New reply.")))
        newStore.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-new"))) {
            it.copy(listen = ListenPlayback.Loading("reply-new"))
        }
        oldStore.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-new"))) {
            it.copy(listen = ListenPlayback.Loading("reply-new"))
        }

        oldStore.send(Action.VisibilityChanged(false)) {
            it.copy(isVisible = false, isLoading = false, listen = ListenPlayback.Idle, newMessagesBaseline = emptySet())
        }
        assertEquals(0, listen.stops.value)

        newStore.send(Action.VisibilityChanged(false)) {
            it.copy(isVisible = false, isLoading = false, listen = ListenPlayback.Idle, newMessagesBaseline = emptySet())
        }
        assertEquals(1, listen.stops.value)
        oldStore.finish()
        newStore.finish()
    }
}
