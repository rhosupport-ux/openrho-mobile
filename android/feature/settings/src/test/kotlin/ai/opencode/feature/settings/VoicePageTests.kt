package ai.opencode.feature.settings

import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.voice.ListenClient
import ai.opencode.feature.voice.ListenPlayback
import ai.opencode.feature.voice.ListenVoice
import ai.opencode.feature.voice.SpeechClient
import ai.opencode.feature.voice.VoiceSharedKeys
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/** Settings › Voice, Read Aloud. */
class VoicePageTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test fun readAloudListsThePhonesVoicesAndATapPicksAndPlaysOne() = runTest {
        val shared = SettingsTestShared()
        val calls = Locked(listOf<String>())
        val voices = listOf(ListenVoice("a", "United States"), ListenVoice("b", "United Kingdom"))
        val store = TestStore(VoiceSettingsFeature.State(), VoiceSettingsFeature(), this) {
            this[SharedStore] = shared.store
            this[SpeechClient] = SpeechClient(read = { _, _, _ -> SpeechClient.Reading(emptyFlow(), {}, {}) }, voices = { voices })
            this[ListenClient] = ListenClient(
                state = MutableStateFlow(ListenPlayback.Idle),
                toggle = { _, _, texts -> calls.update { it + texts.single() } },
                stop = { calls.update { it + "stop" } },
            )
        }
        store.send(VoiceSettingsFeature.Action.ListenPickerAppeared)
        store.receive(VoiceSettingsFeature.Action.ListenVoicesLoaded(voices)) { it.copy(listenVoices = voices) }

        store.send(VoiceSettingsFeature.Action.ListenVoiceTapped("b", "Hi."))
        assertEquals("b", store.withDependencies { ai.opencode.core.sharing.shared(VoiceSharedKeys.listenVoice).value })
        store.send(VoiceSettingsFeature.Action.ListenVoiceTapped(null, "Hi."))
        assertEquals(null, store.withDependencies { ai.opencode.core.sharing.shared(VoiceSharedKeys.listenVoice).value })
        store.send(VoiceSettingsFeature.Action.ListenPickerDisappeared)
        store.finish()
        assertEquals("a pick plays at once, and leaving is quiet", listOf("stop", "Hi.", "stop", "Hi.", "stop"), calls.value)
    }
}
