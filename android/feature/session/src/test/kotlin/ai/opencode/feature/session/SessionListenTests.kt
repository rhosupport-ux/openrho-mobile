// OpenRho origin: new test file for OpenRho's universal Listen (spec §13).
package ai.opencode.feature.session

import ai.opencode.feature.voice.SpeechSupport
import ai.opencode.feature.voice.SpeechClient
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.HapticsRecorder
import ai.opencode.feature.session.SessionTestSupport.LockIsolated
import ai.opencode.feature.session.SessionTestSupport.append
import ai.opencode.feature.session.SessionTestSupport.increment
import ai.opencode.feature.session.SessionTestSupport.settle
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.feature.session.SessionTestSupport.testServer
import ai.opencode.feature.transcript.ReplyListenState
import ai.opencode.feature.voice.ListenClient
import ai.opencode.feature.voice.ListenPlayback
import ai.opencode.feature.voice.RhoVoice
import ai.opencode.feature.voice.RhoVoiceModel
import ai.opencode.feature.voice.RhoVoiceModelsAnswer
import ai.opencode.feature.voice.RhoVoiceSelection
import ai.opencode.feature.voice.RhoVoicesAnswer
import ai.opencode.feature.voice.SpeechSettings
import ai.opencode.feature.voice.VoiceEngine
import ai.opencode.feature.voice.VoiceSharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.server.OpenCodeServer
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Test

/** The session's Listen binding: the glyph toggles the controller, its playback lands in state. */
class SessionListenTests {
    private data class Toggle(val owner: String?, val replyID: String, val texts: List<String>, val server: OpenCodeServer, val settings: SpeechSettings)

    private class FakeListen {
        val toggles = LockIsolated(listOf<Toggle>())
        val stops = LockIsolated(0)
        val playback = MutableStateFlow<ListenPlayback>(ListenPlayback.Idle)
        private var owner: String? = null
        val client = ListenClient(
            state = playback,
            toggle = { replyID, texts, server, settings ->
                toggles.append(Toggle(null, replyID, texts, server, settings))
                playback.value = ListenPlayback.Loading(replyID)
            },
            stop = { stops.update { it + 1 } },
            toggleOwned = { owner, replyID, texts, server, settings ->
                this.owner = owner
                toggles.append(Toggle(owner, replyID, texts, server, settings))
                playback.value = ListenPlayback.Loading(replyID)
            },
            stopOwned = { owner ->
                if (this.owner == owner) {
                    this.owner = null
                    stops.update { it + 1 }
                }
            },
        )
    }

    @Test fun theGlyphTogglesTheControllerWithTheScreensServerAndVoiceSettings() = sessionTest { h ->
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
        assertEquals(testServer, toggle.server)
        assertEquals(SpeechSettings(voiceID = "marin", engineID = "gpt-live"), toggle.settings)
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

    @Test fun omniListenUsesTheConnectedServersModelAndVoiceSelection() = sessionTest { h ->
        val listen = FakeListen()
        val store = h.store(h.makeState()) {
            this[ListenClient] = listen.client
            this[HapticsClient] = HapticsRecorder().client
        }
        store.withDependencies {
            shared(VoiceSharedKeys.voiceEngine).set(VoiceEngine.rhobearOmni)
            shared(VoiceSharedKeys.rhoVoiceSelectionByServer).set(
                mapOf(testServer.persistenceID to RhoVoiceSelection(modelID = "omni-alpha", voiceID = "voice-alpha")),
            )
        }

        store.send(Action.ListenTapped("reply-1", listOf("A reply.")))
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-1"))) {
            it.copy(listen = ListenPlayback.Loading("reply-1"))
        }

        assertEquals(
            SpeechSettings(voiceID = "voice-alpha", engineID = "rhobear-omni", modelID = "omni-alpha"),
            listen.toggles.value.single().settings,
        )
        listen.playback.value = ListenPlayback.Idle
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Idle)) {
            it.copy(listen = ListenPlayback.Idle)
        }
        store.finish()
    }

    @Test fun aRevokedCatalogChoiceFallsBackToTheServerDefaultForListen() = sessionTest { h ->
        val listen = FakeListen()
        val store = h.store(h.makeState()) {
            this[ListenClient] = listen.client
            this[HapticsClient] = HapticsRecorder().client
        }
        store.withDependencies {
            shared(VoiceSharedKeys.voiceEngine).set(VoiceEngine.rhobearOmni)
            shared(VoiceSharedKeys.rhoVoiceSelectionByServer).set(
                mapOf(testServer.persistenceID to RhoVoiceSelection(modelID = "omni-alpha", voiceID = "voice-alpha")),
            )
            shared(VoiceSharedKeys.rhoVoiceModelsByServer).set(
                mapOf(testServer.persistenceID to RhoVoiceModelsAnswer.Listed(listOf(RhoVoiceModel(id = "omni-alpha", available = true)))),
            )
            shared(VoiceSharedKeys.rhoVoicesByServer).set(
                mapOf(testServer.persistenceID to RhoVoicesAnswer.Listed(listOf(RhoVoice(id = "voice-alpha", available = true)))),
            )
        }

        store.send(Action.ListenTapped("reply-1", listOf("A reply.")))
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-1"))) {
            it.copy(listen = ListenPlayback.Loading("reply-1"))
        }
        assertEquals(
            SpeechSettings(voiceID = "voice-alpha", engineID = "rhobear-omni", modelID = "omni-alpha"),
            listen.toggles.value.last().settings,
        )

        // The server stops listing the selected voice: the next Listen must
        // send the server default, never an ID the server no longer offers.
        store.withDependencies {
            shared(VoiceSharedKeys.rhoVoicesByServer).set(
                mapOf(testServer.persistenceID to RhoVoicesAnswer.Listed(listOf(RhoVoice(id = "voice-beta", available = true)))),
            )
        }
        store.send(Action.ListenTapped("reply-2", listOf("Another reply.")))
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Loading("reply-2"))) {
            it.copy(listen = ListenPlayback.Loading("reply-2"))
        }
        assertEquals(
            SpeechSettings(voiceID = null, engineID = "rhobear-omni", modelID = "omni-alpha"),
            listen.toggles.value.last().settings,
        )
        listen.playback.value = ListenPlayback.Idle
        store.receive(Action.ListenPlaybackChanged(ListenPlayback.Idle)) {
            it.copy(listen = ListenPlayback.Idle)
        }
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

    @Test fun theRowsReadThePlaybackPerReply() = with(SessionTranscriptView) {
        assertEquals(emptyMap<String, ReplyListenState>(), ListenPlayback.Idle.rowStates())
        assertEquals(mapOf("r1" to ReplyListenState.Loading), ListenPlayback.Loading("r1").rowStates())
        assertEquals(mapOf("r1" to ReplyListenState.Playing), ListenPlayback.Playing("r1").rowStates())
        assertEquals(mapOf("r1" to ReplyListenState.Paused), ListenPlayback.Paused("r1").rowStates())
        assertEquals(mapOf("r1" to ReplyListenState.Failed), ListenPlayback.Failed("r1").rowStates())
        assertEquals(mapOf("r1" to ReplyListenState.Unavailable), ListenPlayback.Unavailable("r1").rowStates())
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

    /** The button shows only where the server says it can speak, and that is asked once per connection. */
    @Test fun repliesOfferListenOnlyWhereTheServerCanSpeak() = sessionTest { h ->
        for ((answer, offered) in listOf(SpeechSupport.supported to true, SpeechSupport.unsupported to false, SpeechSupport.unknown to false)) {
            val harness = SessionTestSupport.Harness(this)
            val asked = LockIsolated(0)
            fun store() = harness.store(harness.makeState()) {
                this[SpeechClient] = SpeechClient(support = { asked.increment(); answer }, synthesize = { _, _ -> error("unused") })
            }.also { it.exhaustive = false }
            for (screen in 1..2) {
                val store = store()
                assertEquals("Hidden until the server answers", false, store.state.offersListen)
                store.send(Action.Task)
                if (offered) store.receive(Action.ListenOffered) else settle()
                assertEquals("$answer", offered, store.state.offersListen)
            }
            assertEquals("$answer: only no answer is asked again", if (answer == SpeechSupport.unknown) 2 else 1, asked.value)
            harness.skipInFlightEffects()
        }
    }
}
