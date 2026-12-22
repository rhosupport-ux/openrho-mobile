// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.settings

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.voice.RhoVoice
import ai.opencode.feature.voice.RhoVoiceCatalogClient
import ai.opencode.feature.voice.RhoVoiceModel
import ai.opencode.feature.voice.RhoVoiceModelsAnswer
import ai.opencode.feature.voice.RhoVoiceSession
import ai.opencode.feature.voice.RhoVoiceSelection
import ai.opencode.feature.voice.RhoVoicesAnswer
import ai.opencode.feature.voice.ServerVoiceClient
import ai.opencode.feature.voice.ServerVoiceModelsAnswer
import ai.opencode.feature.voice.ServerVoiceSupport
import ai.opencode.feature.voice.VoiceSharedKeys
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import kotlin.time.Duration.Companion.seconds

/**
 * The RHOBEAR section of Settings › Voice's engine picker appears only while
 * the connected server's catalog offers rhobear-omni to this account:
 * unknown, offline, an empty list and all-unavailable all hide it.
 */
class RhoOmniPickerGateTests {
    @get:Rule val isolation = TestIsolationRule()

    private val server = OpenCodeServer(url = "http://127.0.0.1:4096", username = "opencode", password = "secret", name = "My Mac")
    private val alpha = RhoVoiceModel(id = "omni-alpha", name = "Omni Alpha", available = true)
    private val denied = RhoVoiceModel(id = "omni-beta", name = "Omni Beta", available = false)

    private fun SettingsTestShared.save() {
        set(ServerSharedKeys.savedServer, server)
    }

    @Test fun theOmniSectionFollowsOnlyTheConnectedServersCatalog() {
        val shared = SettingsTestShared()
        shared.save()
        shared.read {
            val state = VoiceSettingsFeature.State()
            val answers = shared(VoiceSharedKeys.rhoVoiceModelsByServer)
            assertFalse("Nothing answered", state.rhoOmniAvailable)
            answers.update { it + (server.persistenceID to RhoVoiceModelsAnswer.NoAnswer) }
            assertFalse("The server didn't answer", state.rhoOmniAvailable)
            answers.update { it + (server.persistenceID to RhoVoiceModelsAnswer.Listed(emptyList())) }
            assertFalse("No catalog route", state.rhoOmniAvailable)
            answers.update { it + (server.persistenceID to RhoVoiceModelsAnswer.Listed(listOf(denied))) }
            assertFalse("Nothing available to this account", state.rhoOmniAvailable)
            answers.update { it + (server.persistenceID to RhoVoiceModelsAnswer.Listed(listOf(denied, alpha))) }
            assertTrue("One available model offers it", state.rhoOmniAvailable)
            answers.update { it - server.persistenceID }
            answers.update { it + ("srv_elsewhere" to RhoVoiceModelsAnswer.Listed(listOf(alpha))) }
            assertFalse("Another server's catalog never gates this one", state.rhoOmniAvailable)
        }
    }

    @Test fun taskAsksTheConnectedServerCatalogAndRecordsTheAnswer() = runTest {
        val shared = SettingsTestShared()
        shared.save()
        val clock = TestClock()
        var asked = 0
        var voicesAsked = 0
        val store = TestStore(VoiceSettingsFeature.State(server = server), VoiceSettingsFeature(), this) {
            this[SharedStore] = shared.store
            this[Clock] = clock
            this[ServerVoiceClient] = ServerVoiceClient(
                checkSupport = { ServerVoiceSupport.unknown },
                models = { null },
                createSession = { _, _ -> throw AssertionError("Unused") },
            )
            this[RhoVoiceCatalogClient] = RhoVoiceCatalogClient(
                checkSupport = { ServerVoiceSupport.unknown },
                models = { requested ->
                    asked += 1
                    assertEquals(server, requested)
                    listOf(alpha)
                },
                voices = { requested ->
                    voicesAsked += 1
                    assertEquals(server, requested)
                    emptyList()
                },
                createSession = { _, _ -> throw AssertionError("Unused") },
                resumeSession = { _, _ -> throw AssertionError("Unused") },
                endSession = { _, _ -> },
            )
        }
        store.withDependencies { assertFalse(store.state.rhoOmniAvailable) }
        store.send(VoiceSettingsFeature.Action.Task)
        clock.advance(1.seconds)
        store.receive(
            VoiceSettingsFeature.Action.VoiceModelsLoaded(server.persistenceID, 0, ServerVoiceModelsAnswer.NoAnswer),
        )
        store.receive(
            VoiceSettingsFeature.Action.RhoVoiceModelsLoaded(server.persistenceID, 0, RhoVoiceModelsAnswer.Listed(listOf(alpha))),
        )
        store.receive(
            VoiceSettingsFeature.Action.RhoVoicesLoaded(server.persistenceID, 0, RhoVoicesAnswer.Listed(emptyList())),
        )
        assertEquals(1, asked)
        assertEquals(1, voicesAsked)
        assertEquals(
            mapOf(server.persistenceID to RhoVoiceModelsAnswer.Listed(listOf(alpha))),
            shared.get(VoiceSharedKeys.rhoVoiceModelsByServer),
        )
        store.withDependencies { assertTrue(store.state.rhoOmniAvailable) }
        store.finish()
    }

    @Test fun selectionsAcceptOnlyAvailableCatalogIDsAndStayScopedToTheirServer() = runTest {
        val shared = SettingsTestShared()
        shared.save()
        val studio = server.copy(url = "http://studio.local:4096", name = "Studio")
        val voice = RhoVoice(id = "voice-alpha", name = "Alpha", available = true)
        shared.set(
            VoiceSharedKeys.rhoVoiceModelsByServer,
            mapOf(server.persistenceID to RhoVoiceModelsAnswer.Listed(listOf(alpha, denied))),
        )
        shared.set(VoiceSharedKeys.rhoVoicesByServer, mapOf(server.persistenceID to RhoVoicesAnswer.Listed(listOf(voice))))
        shared.set(
            VoiceSharedKeys.rhoVoiceSelectionByServer,
            mapOf(studio.persistenceID to RhoVoiceSelection(modelID = "studio-model", voiceID = "studio-voice")),
        )
        val store = TestStore(VoiceSettingsFeature.State(server = server), VoiceSettingsFeature(), this) {
            this[SharedStore] = shared.store
        }

        store.send(VoiceSettingsFeature.Action.RhoVoiceModelSelected(server.persistenceID, alpha.id))
        store.send(VoiceSettingsFeature.Action.RhoVoiceSelected(server.persistenceID, voice.id))
        store.send(VoiceSettingsFeature.Action.RhoVoiceModelSelected(server.persistenceID, denied.id))
        store.send(VoiceSettingsFeature.Action.RhoVoiceSelected(server.persistenceID, "not-listed"))
        store.send(VoiceSettingsFeature.Action.RhoVoiceModelSelected(studio.persistenceID, alpha.id))

        assertEquals(
            mapOf(
                server.persistenceID to RhoVoiceSelection(modelID = alpha.id, voiceID = voice.id),
                studio.persistenceID to RhoVoiceSelection(modelID = "studio-model", voiceID = "studio-voice"),
            ),
            shared.get(VoiceSharedKeys.rhoVoiceSelectionByServer),
        )
        store.finish()
    }
}
