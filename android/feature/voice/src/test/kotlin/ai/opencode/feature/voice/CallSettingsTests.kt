// OpenRho origin: new file.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.sharing.shared
import ai.opencode.feature.voice.VoiceFeature.Action
import ai.opencode.feature.voice.VoiceFeature.State
import ai.opencode.feature.voice.VoiceFeatureTestSupport.EventStream
import ai.opencode.feature.voice.VoiceFeatureTestSupport.LockIsolated
import ai.opencode.feature.voice.VoiceFeatureTestSupport.append
import ai.opencode.feature.voice.VoiceFeatureTestSupport.copy
import ai.opencode.feature.voice.VoiceFeatureTestSupport.date
import ai.opencode.feature.voice.VoiceFeatureTestSupport.live
import ai.opencode.feature.voice.VoiceFeatureTestSupport.receive
import ai.opencode.feature.voice.VoiceFeatureTestSupport.server
import ai.opencode.feature.voice.VoiceFeatureTestSupport.session
import ai.opencode.feature.voice.VoiceFeatureTestSupport.setAPIKey
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceCall
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceTest
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** The call's gear, what a change in Settings › Voice waits for, and Restart call. */
class CallSettingsTests {
    private val started = CallSettings(
        way = TalkWay.ownKey, engine = VoiceEngine.realtime, provider = ServerVoiceProvider.openAI, server = VoiceServerChoice.Automatic,
        delegator = VoiceDelegatorChoice.BuiltIn, voice = CallVoice.marin, rho = emptyMap(), turns = VoiceTurns(),
    )

    @Test fun onlyWhatTheNextCallReadsWaitsForIt() {
        assertEquals(emptySet<CallSetting>(), started.changes(started))
        assertEquals(setOf(CallSetting.Voice), started.copy(voice = CallVoice.cedar).changes(started))
        assertEquals(setOf(CallSetting.Turns), started.copy(turns = VoiceTurns(mode = VoiceTurns.Mode.simple)).changes(started))
        assertEquals(setOf(CallSetting.Delegator), started.copy(delegator = VoiceDelegatorChoice.ViewedSession).changes(started))
        assertEquals(setOf(CallSetting.Provider), started.copy(server = VoiceServerChoice.Phone).changes(started))
        // GPT-Live takes its own turns: the saved ones change nothing for it.
        val live = started.copy(engine = VoiceEngine.gptLive)
        assertEquals(emptySet<CallSetting>(), live.copy(turns = VoiceTurns(mode = VoiceTurns.Mode.simple)).changes(live))
        assertEquals(setOf(CallSetting.Talk), live.changes(started))
    }

    @Test fun aFreeCallWaitsOnlyForAnotherWayToTalk() {
        val free = started.copy(way = TalkWay.free)
        assertEquals(emptySet<CallSetting>(), free.copy(voice = CallVoice.cedar, server = VoiceServerChoice.Phone).changes(free))
        assertEquals(setOf(CallSetting.Talk), free.copy(way = TalkWay.ownKey).changes(free))
    }

    @Test fun theGearLeavesTheCallAsTheOrbAndClosingSettingsBringsItBack() = voiceTest { h ->
        val full = h.state { State(server, session) }.live().let { it.copy(floatingStage = it.floatingStage.copy(stage = FloatingCallStage.full)) }
        val store = h.store(full)
        store.send(Action.SettingsTapped) {
            it.copy(stageBeforeSettings = FloatingCallStage.full, floatingStage = it.floatingStage.copy(stage = FloatingCallStage.orb))
        }
        store.receive(Action.Delegate(VoiceFeature.DelegateAction.OpenVoiceSettings(VoiceSettingsPage.voice)))
        store.send(Action.SettingsClosed) {
            it.copy(stageBeforeSettings = null, floatingStage = it.floatingStage.copy(stage = FloatingCallStage.full))
        }
        // Settings opened any other way leaves the call alone.
        store.send(Action.SettingsClosed)
    }

    @Test fun restartingHangsUpAndCallsAgainKeepingTheTalk() = voiceTest { h ->
        val now = LockIsolated(date(100))
        val calls = LockIsolated(listOf<EventStream>())
        val ends = LockIsolated(0)
        val store = h.store(h.state { State(server, session) }) {
            this[DateClient] = DateClient { now.value }
            this[Clock] = TestClock()
            voiceCall {
                copy(
                    start = { _, _ ->
                        val stream = EventStream()
                        calls.append(stream)
                        stream.events
                    },
                    end = { ends.update { it + 1 } },
                )
            }
        }
        store.exhaustive = false
        store.setAPIKey("sk-test")

        store.send(Action.Start)
        val before = store.state.startedSettings
        assertNotNull(before)
        VoiceFeatureTestSupport.eventually { calls.value.isNotEmpty() }
        calls.value[0].yield(VoiceCallEvent.Connected)
        store.receive(Action.CallEvent::class) { it.live() }
        calls.value[0].yield(VoiceCallEvent.UserTranscript("u1", "Fix the login page", true))
        store.receive(Action.CallEvent::class)
        store.withDependencies { shared(VoiceSharedKeys.callVoice).set(CallVoice.cedar) }

        now.setValue(date(200))
        store.send(Action.RestartTapped) { it.withPhase(State.Phase.Connecting) }
        assertNull("Nothing waits any more", store.state.startedSettings)
        store.receive(Action.RestartReady)
        store.receive(Action.Start)
        assertEquals("The old call was hung up once", 1, ends.value)
        assertEquals("The new call knows what was said", listOf("user: Fix the login page"), store.state.previousCallTail)
        assertEquals(session.id, store.state.target.sessionID)
        assertNotEquals("The new call runs on what was saved", before, store.state.startedSettings)
        VoiceFeatureTestSupport.eventually { calls.value.size == 2 }
        h.skipInFlightEffects()
    }

    @Test fun endingDuringARestartStartsNoCall() = voiceTest { h ->
        // The old call is still hanging up when End is pressed.
        val hungUp = CompletableDeferred<Unit>()
        val store = h.store(h.state { State(server, session) }.live()) {
            this[DateClient] = DateClient.constant(date(100))
            this[Clock] = TestClock()
            voiceCall { copy(end = { hungUp.await() }) }
        }
        store.exhaustive = false
        store.send(Action.RestartTapped)
        store.send(Action.EndTapped) { it.withPhase(State.Phase.Ended) }
        hungUp.complete(Unit)
        store.receive(Action.RestartReady)
        assertEquals(State.Phase.Ended, store.state.phase)
        h.skipInFlightEffects()
    }
}
