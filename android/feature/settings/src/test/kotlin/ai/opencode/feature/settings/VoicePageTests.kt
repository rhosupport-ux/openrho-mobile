package ai.opencode.feature.settings

import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.voice.ListenClient
import ai.opencode.feature.voice.ListenPlayback
import ai.opencode.feature.voice.ListenVoice
import ai.opencode.feature.voice.SpeechClient
import ai.opencode.feature.voice.VoiceEngine
import ai.opencode.feature.voice.VoiceSharedKeys
import ai.opencode.feature.voice.VoiceTurns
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

    @Test fun aKeySaysWhoseItIsAndCallsMoveToItsModel() = runTest {
        val shared = SettingsTestShared()
        val store = TestStore(VoiceSettingsFeature.State(), VoiceSettingsFeature(), this) { this[SharedStore] = shared.store }
        fun engine() = store.withDependencies { ai.opencode.core.sharing.shared(VoiceSharedKeys.voiceEngine).value }
        fun key(key: ai.opencode.core.sharing.SharedKey<String?>) = store.withDependencies { ai.opencode.core.sharing.shared(key).value }
        store.send(VoiceSettingsFeature.Action.ApiKeyEdited("xai-one"))
        assertEquals(VoiceEngine.grok, engine())
        assertEquals("xai-one", key(SharedKeys.xaiAPIKey))
        store.send(VoiceSettingsFeature.Action.ApiKeyEdited("sk-two"))
        assertEquals(VoiceEngine.gptLive, engine())
        assertEquals("sk-two", key(SharedKeys.openAIAPIKey))
        assertEquals("the other key stays", "xai-one", key(SharedKeys.xaiAPIKey))
        store.send(VoiceSettingsFeature.Action.ApiKeyEdited("AIzaThree")) {
            it.copy(keyVerificationError = ai.opencode.core.strings.localized(R.string.settings_voice_page_key_google))
        }
        assertEquals("a Google key is no use on the phone, and is not kept", "sk-two", key(SharedKeys.openAIAPIKey))
        for ((typed, name) in listOf("sk-ant-four" to "Anthropic", "sk-or-five" to "OpenRouter")) {
            store.send(VoiceSettingsFeature.Action.ApiKeyEdited(typed)) {
                it.copy(keyVerificationError = ai.opencode.core.strings.localized(R.string.settings_voice_page_key_chat, name))
            }
            assertEquals("a chat provider's key never goes to OpenAI", "sk-two", key(SharedKeys.openAIAPIKey))
        }
        store.finish()
    }

    @Test fun turnsAndSpeedAreKept() = runTest {
        val shared = SettingsTestShared()
        val store = TestStore(VoiceSettingsFeature.State(), VoiceSettingsFeature(), this) { this[SharedStore] = shared.store }
        val turns = VoiceTurns(VoiceTurns.Mode.simple, pause = 1200, loudness = 70)
        store.send(VoiceSettingsFeature.Action.TurnsChanged(turns))
        store.send(VoiceSettingsFeature.Action.ListenSpeedPicked(1.5f))
        assertEquals(turns, store.withDependencies { ai.opencode.core.sharing.shared(VoiceSharedKeys.voiceTurns).value })
        assertEquals(1.5f, store.withDependencies { ai.opencode.core.sharing.shared(VoiceSharedKeys.listenSpeed).value })
        store.finish()
    }
}
