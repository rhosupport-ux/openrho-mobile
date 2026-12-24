package ai.opencode.feature.settings

import ai.opencode.core.sharing.SessionListGrouping
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.sharing.sessionListGroupingOptions
import ai.opencode.core.sharing.sessionListOptionsOn
import ai.opencode.core.sharing.shown
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.voice.ServerVoiceClient
import ai.opencode.feature.voice.ServerVoiceModel
import ai.opencode.feature.voice.ServerVoiceModelsAnswer
import ai.opencode.feature.voice.ServerVoiceSupport
import ai.opencode.feature.voice.VoiceSharedKeys
import ai.opencode.server.OpenCodeServer
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class HomeChildFeatureTests {
    @get:Rule val isolation = TestIsolationRule()

    private val server = OpenCodeServer(url = "https://home.example", username = "", password = "")

    /** Automatic also asks the connected server's voice models, so a call knows before it starts whether the server or this phone takes it. */
    @Test fun settingsChecksSupportForItsScopedServer() = runTest {
        val shared = SettingsTestShared()
        val gptLive = ServerVoiceModel(model = "gpt-live-1", provider = "openai", available = true)
        val store = TestStore(HomeSettingsFeature.State(server = server), HomeSettingsFeature(), this) {
            this[SharedStore] = shared.store
            this[ServerVoiceClient] = ServerVoiceClient(
                checkSupport = { requested ->
                    assertEquals(server, requested)
                    ServerVoiceSupport.supported
                },
                models = { requested ->
                    assertEquals(server, requested)
                    listOf(gptLive)
                },
                createSession = { _, _ -> throw AssertionError("Unused") },
            )
        }
        store.send(HomeSettingsFeature.Action.CheckServerVoiceSupport)
        store.receive(HomeSettingsFeature.Action.VoiceModelsLoaded(server.persistenceID, 0, ServerVoiceModelsAnswer.Listed(listOf(gptLive))))
        store.receive(HomeSettingsFeature.Action.ServerVoiceSupportLoaded(server.persistenceID, ServerVoiceSupport.supported))
        assertEquals(ServerVoiceSupport.supported, shared.get(VoiceSharedKeys.serverVoiceSupportByServer)[server.persistenceID])
        assertEquals(ServerVoiceModelsAnswer.Listed(listOf(gptLive)), shared.get(VoiceSharedKeys.voiceModelsByServer)[server.persistenceID])
        store.finish()
    }

    /** The list and Settings appear for the experiment, or for a second saved computer; Computer needs that second one. */
    @Test fun sessionListSettingsShowForASecondComputerAndOfferItGrouping() {
        assertTrue(!sessionListOptionsOn(experimentOn = false, savedServers = 1))
        assertTrue(sessionListOptionsOn(experimentOn = true, savedServers = 1))
        assertTrue(sessionListOptionsOn(experimentOn = false, savedServers = 2))

        assertEquals(listOf(SessionListGrouping.None, SessionListGrouping.Date, SessionListGrouping.Project), sessionListGroupingOptions(savedServers = 1))
        assertEquals(SessionListGrouping.entries, sessionListGroupingOptions(savedServers = 2))
        assertEquals("Computer", SessionListGrouping.Computer.title)
    }

    /** Nobody has to find Group By: a second computer groups the list by itself, and one computer says None. */
    @Test fun theListGroupsByComputerUntilAnotherIsPicked() {
        assertEquals(SessionListGrouping.Computer, SharedKeys.sessionListGrouping.default)
        assertEquals(SessionListGrouping.None, SessionListGrouping.Computer.shown(savedServers = 1))
        assertEquals(SessionListGrouping.Computer, SessionListGrouping.Computer.shown(savedServers = 2))
        assertEquals(SessionListGrouping.Date, SessionListGrouping.Date.shown(savedServers = 1))
    }
}
