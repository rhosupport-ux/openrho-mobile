// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.server.OpenCodeServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

/** rhobear-omni's route: server-only, honest about what it can't do. */
class RhoOmniRouteTests {
    private val server = OpenCodeServer(url = "http://localhost:4096", username = "", password = "")
    private val context = VoiceInstructions.Context(
        sessionTitle = "Routing",
        directoryName = "/project",
        recentMessages = emptyList(),
        previousTail = emptyList(),
        previousEndedAt = Instant.EPOCH,
    )

    @Test fun omniResolvesOnAnEnabledServerWithRoutes() {
        for (support in listOf(ServerVoiceSupport.unknown, ServerVoiceSupport.checking, ServerVoiceSupport.supported)) {
            assertEquals(
                "support: $support",
                VoiceRoute.serverRhoOmni,
                VoiceRoute.resolve(
                    selectedEngine = VoiceEngine.rhobearOmni,
                    serverVoiceEnabled = true,
                    serverVoiceProvider = ServerVoiceProvider.openAI,
                    serverVoiceSupport = support,
                    hasOpenAIKey = false,
                    hasXAIKey = false,
                ),
            )
        }
    }

    @Test fun omniNeverFallsBackToAPhoneKey() {
        for (enabled in listOf(false, true)) {
            for (openAI in listOf(false, true)) {
                for (xai in listOf(false, true)) {
                    val route = VoiceRoute.resolve(
                        selectedEngine = VoiceEngine.rhobearOmni,
                        serverVoiceEnabled = enabled,
                        serverVoiceProvider = ServerVoiceProvider.openAI,
                        serverVoiceSupport = if (enabled) ServerVoiceSupport.unsupported else ServerVoiceSupport.supported,
                        hasOpenAIKey = openAI,
                        hasXAIKey = xai,
                    )
                    // Broker off or routes missing: unavailable, with keys never consulted.
                    assertEquals(
                        "enabled: $enabled, openAI: $openAI, xai: $xai",
                        VoiceRoute.Unavailable(VoiceRoute.Reason.ServerUnsupported),
                        route,
                    )
                    assertFalse(route is VoiceRoute.PhoneKey)
                }
            }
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

    @Test fun omniSessionConfigCarriesTheBrainAndCatalogVoice() {
        val attached = VoiceRoute.serverRhoOmni.sessionConfig(
            voice = CallVoice.default, context = context, isAtEar = false,
            server = server, omniTargetSessionID = "ses_1", omniVoice = "catalog-voice",
        )
        assertEquals(VoiceEngine.rhobearOmni, attached.engine)
        assertEquals(server, attached.serverVoice)
        assertEquals(ServerVoiceProvider.rhobearOmni, attached.provider)
        assertEquals(
            RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_1", voice = "catalog-voice"),
            attached.omni,
        )
        // Omni's delegate/end tools ride the same bridge as the other engines.
        assertEquals(VoiceInstructions.tools, attached.tools)

        val unattached = VoiceRoute.serverRhoOmni.sessionConfig(
            voice = CallVoice.default, context = context, isAtEar = false, server = server,
        )
        assertEquals(RhoOmniOptions(brain = RhoOmniBrain.conversation), unattached.omni)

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
