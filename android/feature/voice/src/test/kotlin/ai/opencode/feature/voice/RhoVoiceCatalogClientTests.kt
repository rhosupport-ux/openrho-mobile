// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyValues
import ai.opencode.core.sharing.shared
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeTransport
import kotlinx.coroutines.runBlocking
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.time.Instant

/**
 * The paired server's omni catalog and session routes (`/v1/voice/…`,
 * OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md §8) and the account voice
 * entitlement boundary (§12). Parsers never invent availability: unknown
 * stays unknown, a 404 list route is an empty catalog, and refusals keep
 * their status.
 */
class RhoVoiceCatalogClientTests {
    private fun bytes(text: String): ByteArray = text.trimIndent().toByteArray()

    @Test fun openAPIDetectsTheOmniSessionRoute() {
        val supported = bytes(
            """
            {
              "openapi": "3.1.0",
              "paths": {
                "/api/info": { "get": {} },
                "/v1/voice/session": { "post": {} }
              }
            }
            """,
        )
        assertEquals(ServerVoiceSupport.supported, RhoVoiceSupportDetector.support(supported))
        val missing = bytes("""{ "openapi": "3.1.0", "paths": { "/api/info": { "get": {} } } }""")
        assertEquals(ServerVoiceSupport.unsupported, RhoVoiceSupportDetector.support(missing))
        assertEquals(ServerVoiceSupport.unknown, RhoVoiceSupportDetector.support(ByteArray(0)))
        assertEquals(ServerVoiceSupport.unknown, RhoVoiceSupportDetector.support(bytes("not json")))
        assertEquals(ServerVoiceSupport.unknown, RhoVoiceSupportDetector.support(bytes("""{"openapi":"3.1.0"}""")))
    }

    @Test fun modelsParseWithAvailabilityAndEntitlement() {
        val answer = RhoVoiceCatalog.models(
            bytes(
                """
                {
                  "data": {
                    "models": [
                      { "id": "omni-alpha", "name": "Omni Alpha", "available": true, "entitlement": "included" },
                      { "id": "omni-beta", "name": "Omni Beta", "available": false, "entitlement": "upgrade" }
                    ]
                  }
                }
                """,
            ),
        )
        assertEquals(2, answer.size)
        assertEquals(RhoVoiceModel(id = "omni-alpha", name = "Omni Alpha", available = true, entitlement = "included"), answer[0])
        assertEquals(RhoVoiceModel(id = "omni-beta", name = "Omni Beta", available = false, entitlement = "upgrade"), answer[1])
        assertTrue(RhoVoiceCatalog.offersOmni(answer))
        assertFalse(RhoVoiceCatalog.offersOmni(listOf(answer[1])))
        assertFalse(RhoVoiceCatalog.offersOmni(emptyList()))
    }

    @Test fun voicesParseWithAvailability() {
        val voices = RhoVoiceCatalog.voices(
            bytes(
                """
                {
                  "data": {
                    "voices": [
                      { "id": "rho-calm", "name": "Calm", "available": true },
                      { "id": "rho-bright", "available": false }
                    ]
                  }
                }
                """,
            ),
        )
        assertEquals(
            listOf(
                RhoVoice(id = "rho-calm", name = "Calm", available = true),
                RhoVoice(id = "rho-bright", name = null, available = false),
            ),
            voices,
        )
    }

    @Test fun sessionEnvelopeReadsTheWebsocketTransport() {
        val session = RhoVoiceSessionEnvelope.parse(
            bytes(
                """
                {
                  "data": {
                    "voiceSessionID": "vs_1",
                    "expiresAt": 2000000000,
                    "transport": { "type": "websocket", "url": "wss://server.local/v1/voice/ws", "token": "tok_1" }
                  }
                }
                """,
            ),
        )
        assertEquals("vs_1", session.voiceSessionID)
        assertEquals(RhoOmniTarget(url = "wss://server.local/v1/voice/ws", token = "tok_1"), session.transport)
        assertEquals(Instant.ofEpochSecond(2_000_000_000), session.expiresAt)
    }

    @Test fun sessionEnvelopeRejectsOtherTransportsAndMissingFields() {
        for (bad in listOf(
            """{"data":{"voiceSessionID":"vs_1","transport":{"type":"webrtc","sdp":"x"}}}""",
            """{"data":{"voiceSessionID":"vs_1","transport":{"type":"websocket","url":"wss://x"}}}""",
            """{"data":{"transport":{"type":"websocket","url":"wss://x","token":"t"}}}""",
            """{"voiceSessionID":"vs_1"}""",
            """not json""",
        )) {
            try {
                RhoVoiceSessionEnvelope.parse(bytes(bad))
                fail("Expected rejection: $bad")
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    @Test fun refusalsKeepTheirStatusAndMessage() {
        assertEquals(RhoVoiceError.UnsupportedRoute, RhoVoiceError.fromHTTPResponse(404, ByteArray(0)))
        val quota = bytes("""{"error":{"message":"Voice needs the Omni plan."}}""")
        assertEquals(
            RhoVoiceError.Rejected(status = 402, message = "Couldn’t start voice: Voice needs the Omni plan."),
            RhoVoiceError.fromHTTPResponse(402, quota),
        )
        assertEquals(
            RhoVoiceError.Rejected(status = 503, message = "Couldn’t start voice (HTTP 503)."),
            RhoVoiceError.fromHTTPResponse(503, ByteArray(0)),
        )
    }

    @Test fun entitlementParsesAllowedPlanAndRenewal() {
        val entitlement = RhoAccountEntitlement.parse(
            bytes(
                """
                {
                  "data": {
                    "voice": { "allowed": true, "plan": "omni", "renewURL": "https://account.example/renew" }
                  }
                }
                """,
            ),
        )
        assertEquals(
            RhoVoiceEntitlement(allowed = true, plan = "omni", renewURL = "https://account.example/renew"),
            entitlement,
        )
        val denied = RhoAccountEntitlement.parse(bytes("""{"data":{"voice":{"allowed":false}}}"""))
        assertEquals(RhoVoiceEntitlement(allowed = false), denied)
        // Anything unreadable is unknown, never a silent allow or deny.
        assertNull(RhoAccountEntitlement.parse(bytes("not json")))
        assertNull(RhoAccountEntitlement.parse(bytes("""{"data":{}}""")))
    }

    @Test fun sessionRequestBodyOmitsNullChoices() {
        val bare = RhoVoiceSessionRequest().json
        assertNull(bare["model"])
        assertNull(bare["voice"])
        val chosen = RhoVoiceSessionRequest(model = "omni-alpha", voice = "rho-calm").json
        assertEquals("omni-alpha", chosen["model"]?.stringValue)
        assertEquals("rho-calm", chosen["voice"]?.stringValue)
    }

    @Test fun resumePostsAnExplicitEmptyBodyToTheLiveTransport() = runBlocking {
        val server = OpenCodeServer(url = "http://127.0.0.1:4096", username = "", password = "")
        var method: String? = null
        var path: String? = null
        var bodySize: Long? = null
        val transport = OkHttpClient.Builder().addInterceptor(Interceptor { chain ->
            val request = chain.request()
            method = request.method
            path = request.url.encodedPath
            bodySize = request.body?.let { body ->
                Buffer().also(body::writeTo).size
            }
            val payload = """{"data":{"voiceSessionID":"vs_1","transport":{"type":"websocket","url":"wss://server.local/voice","token":"tok"}}}"""
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(200).message("OK")
                .body(payload.toResponseBody("application/json".toMediaType())).build()
        }).build()
        val values = DependencyValues.testing().update {
            this[OpenCodeTransport] = OpenCodeTransport(transport, transport, transport, transport)
        }
        val resumed = DependencyValues.withValues(values) {
            runBlocking { RhoVoiceCatalogClient.liveValue.resumeSession(server, "vs_1") }
        }
        assertEquals("vs_1", resumed.voiceSessionID)
        assertEquals("POST", method)
        assertEquals("/v1/voice/session/vs_1/resume", path)
        assertEquals(0L, bodySize)
    }

    @Test fun invalidatingAServerDropsItsModelsAndVoicesAnswersTogether() {
        SpeechTestShared().run {
            val serverID = "server-1"
            shared(VoiceSharedKeys.rhoVoiceModelsByServer).set(mapOf(serverID to RhoVoiceModelsAnswer.Listed(emptyList())))
            shared(VoiceSharedKeys.rhoVoicesByServer).set(mapOf(serverID to RhoVoicesAnswer.Listed(emptyList())))

            RhoVoiceModelsCache.invalidate(serverID)

            assertNull(shared(VoiceSharedKeys.rhoVoiceModelsByServer).value[serverID])
            assertNull("The voices cache drops with the models cache", shared(VoiceSharedKeys.rhoVoicesByServer).value[serverID])
        }
    }

    @Test fun theEffectiveSelectionFallsBackToTheServerDefaultWhenTheCatalogRevokesIt() {
        SpeechTestShared().run {
            val serverID = "server-1"
            shared(VoiceSharedKeys.rhoVoiceSelectionByServer).set(
                mapOf(serverID to RhoVoiceSelection(modelID = "omni-alpha", voiceID = "voice-alpha")),
            )
            shared(VoiceSharedKeys.rhoVoiceModelsByServer).set(
                mapOf(serverID to RhoVoiceModelsAnswer.Listed(listOf(RhoVoiceModel(id = "omni-alpha", available = true)))),
            )
            shared(VoiceSharedKeys.rhoVoicesByServer).set(
                mapOf(serverID to RhoVoicesAnswer.Listed(listOf(RhoVoice(id = "voice-alpha", available = true)))),
            )
            assertEquals(
                RhoVoiceSelection(modelID = "omni-alpha", voiceID = "voice-alpha"),
                RhoVoiceSelectionResolver.effective(serverID),
            )

            // The server withdraws the voice; the model remains listed.
            shared(VoiceSharedKeys.rhoVoicesByServer).set(
                mapOf(serverID to RhoVoicesAnswer.Listed(listOf(RhoVoice(id = "voice-beta", available = true)))),
            )
            assertEquals(
                RhoVoiceSelection(modelID = "omni-alpha", voiceID = null),
                RhoVoiceSelectionResolver.effective(serverID),
            )

        }
    }

    @Test fun aRevokedChoiceStaysRevokedAfterAReconnectOrAnUnansweredRefresh() {
        SpeechTestShared().run {
            val serverID = "server-1"
            val other = "server-2"
            val alpha = RhoVoiceSelection(modelID = "omni-alpha", voiceID = "voice-alpha")
            shared(VoiceSharedKeys.rhoVoiceSelectionByServer).set(mapOf(serverID to alpha, other to alpha))
            val asked = RhoVoiceModelsCache.epoch(serverID)
            RhoVoiceModelsCache.record(RhoVoiceModelsAnswer.Listed(listOf(RhoVoiceModel(id = "omni-alpha", available = true))), serverID, asked)
            RhoVoiceModelsCache.recordVoices(RhoVoicesAnswer.Listed(listOf(RhoVoice(id = "voice-alpha", available = true))), serverID, asked)
            assertEquals(alpha, RhoVoiceSelectionResolver.effective(serverID))

            // The server withdraws both: the model is listed but unavailable, the voice is gone.
            RhoVoiceModelsCache.record(RhoVoiceModelsAnswer.Listed(listOf(RhoVoiceModel(id = "omni-alpha", available = false))), serverID, asked)
            RhoVoiceModelsCache.recordVoices(RhoVoicesAnswer.Listed(listOf(RhoVoice(id = "voice-beta", available = true))), serverID, asked)
            assertEquals(RhoVoiceSelection(), RhoVoiceSelectionResolver.effective(serverID))

            // Reconnect: the answers are dropped, and a refresh that gets no answer revives nothing.
            RhoVoiceModelsCache.invalidate(serverID)
            val next = RhoVoiceModelsCache.epoch(serverID)
            RhoVoiceModelsCache.record(RhoVoiceModelsAnswer.NoAnswer, serverID, next)
            RhoVoiceModelsCache.recordVoices(RhoVoicesAnswer.NoAnswer, serverID, next)
            assertEquals(RhoVoiceSelection(), RhoVoiceSelectionResolver.effective(serverID))
            assertEquals(RhoVoiceSelection(), shared(VoiceSharedKeys.rhoVoiceSelectionByServer).value[serverID])

            // Another server's choice is its own.
            assertEquals(alpha, shared(VoiceSharedKeys.rhoVoiceSelectionByServer).value[other])
        }
    }

    @Test fun aStaleCatalogAnswerNeverClearsAChoice() {
        SpeechTestShared().run {
            val serverID = "server-1"
            val alpha = RhoVoiceSelection(modelID = "omni-alpha", voiceID = "voice-alpha")
            shared(VoiceSharedKeys.rhoVoiceSelectionByServer).set(mapOf(serverID to alpha))
            val stale = RhoVoiceModelsCache.epoch(serverID)
            RhoVoiceModelsCache.invalidate(serverID)

            assertFalse(RhoVoiceModelsCache.record(RhoVoiceModelsAnswer.Listed(emptyList()), serverID, stale))
            assertFalse(RhoVoiceModelsCache.recordVoices(RhoVoicesAnswer.Listed(emptyList()), serverID, stale))
            assertEquals(alpha, shared(VoiceSharedKeys.rhoVoiceSelectionByServer).value[serverID])
            // Not yet answered (unknown) is not revoked: the saved choice is what a request carries.
            assertEquals(alpha, RhoVoiceSelectionResolver.effective(serverID))
        }
    }
}
