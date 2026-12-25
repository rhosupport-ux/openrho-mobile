// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.server.OpenCodeServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

/** rhobear-omni's route: the person's RHOBEAR account and nothing else. */
class RhoOmniRouteTests {
    private val server = OpenCodeServer(url = "http://localhost:4096", username = "", password = "")
    private val context = VoiceInstructions.Context(
        sessionTitle = "Routing",
        directoryName = "/project",
        recentMessages = emptyList(),
        previousTail = emptyList(),
        previousEndedAt = Instant.EPOCH,
    )

    @Test fun omniNeedsNoServerAndNoKeyAndIsNeverSwapped() {
        for (enabled in listOf(false, true)) for (keys in listOf(false, true)) for (support in listOf(ServerVoiceSupport.unknown, ServerVoiceSupport.unsupported)) {
            val route = VoiceRoute.resolve(
                selectedEngine = VoiceEngine.rhobearOmni,
                serverVoiceEnabled = enabled,
                serverVoiceProvider = ServerVoiceProvider.openAI,
                serverVoiceSupport = support,
                hasOpenAIKey = keys,
                hasXAIKey = keys,
            )
            assertEquals("enabled: $enabled, keys: $keys, support: $support", VoiceRoute.serverRhoOmni, route)
        }
    }

    @Test fun omniRouteDescribesItselfHonestly() {
        val route = VoiceRoute.serverRhoOmni
        assertEquals(VoiceEngine.rhobearOmni, route.engine)
        assertEquals("rhobear-omni", route.logEngine)
        assertEquals(ServerVoiceProvider.rhobearOmni, route.provider)
        assertEquals(VoiceKeySource.Server(providerName = "RHOBEAR"), route.keySource)
        assertTrue(route.isAvailable)
        assertTrue(route.isServer)
        assertFalse(route.warmsPhoneConnection)
        assertFalse(route.usesBrokerDelegator)
    }

    @Test fun omniSessionConfigCarriesTheVoice() {
        val config = VoiceRoute.serverRhoOmni.sessionConfig(
            voice = CallVoice.default, context = context, isAtEar = false, server = server, omniVoice = "alba",
        )
        assertEquals(VoiceEngine.rhobearOmni, config.engine)
        assertEquals(RhoOmniOptions(voice = "alba"), config.omni)
        val other = VoiceRoute.serverOpenAI(VoiceRoute.OpenAI.realtime).sessionConfig(
            voice = CallVoice.default, context = context, isAtEar = false, server = server,
        )
        assertNull(other.omni)
    }

    @Test fun omniEngineHasNoPhoneKeyAndIsNotMigrated() {
        assertNull(VoiceEngine.rhobearOmni.apiKey(openAI = "a", xAI = "b"))
        assertFalse(VoiceEngine.rhobearOmni.hasVerifiedAPIKey(openAI = "a", xAI = null, verifiedFingerprint = "fp"))
        assertEquals(VoiceEngine.rhobearOmni, VoiceEngine.rhobearOmni.migratedToGPTLive(openAI = "a", verifiedFingerprint = "fp"))
        assertEquals("RHOBEAR Omni", VoiceEngine.rhobearOmni.title)
        assertEquals("RHOBEAR", VoiceEngine.rhobearOmni.provider.displayName)
        // The key-entry rows and broker-provider rows stay as they were.
        assertEquals(listOf(VoiceProvider.openAI, VoiceProvider.xAI), VoiceProvider.allCases)
        assertEquals(listOf(ServerVoiceProvider.openAI, ServerVoiceProvider.geminiLive), ServerVoiceProvider.allCases)
    }
}
