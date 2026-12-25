// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyValues
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.sharing.shared
import ai.opencode.server.OpenCodeTransport
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.rhobear.RhobearAccount
import kotlinx.coroutines.runBlocking
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Omni at `api.rhobear.ai` with the phone's own account; anything but a list keeps it hidden. */
class RhoVoiceCatalogClientTests {
    private val asked = mutableListOf<Request>()

    /** One request against the live client, signed in unless [account] says otherwise. */
    private fun <T> ask(status: Int, body: String, account: RhobearAccount? = RhobearAccount("tok"), block: suspend RhoVoiceCatalogClient.() -> T): T {
        val http = OkHttpClient.Builder().addInterceptor(
            Interceptor { chain ->
                asked += chain.request()
                Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(status).message("")
                    .body(body.toResponseBody("application/json".toMediaType())).build()
            },
        ).build()
        val values = DependencyValues.testing().update {
            this[SharedStore] = SharedStore.inMemory()
            this[OpenCodeTransport] = OpenCodeTransport(http, http, http, http)
        }
        return DependencyValues.withValues(values) {
            shared(ServerSharedKeys.rhobearAccount).set(account)
            runBlocking { RhoVoiceCatalogClient.liveValue.block() }
        }
    }

    private fun sent(request: Request): String = Buffer().also { request.body?.writeTo(it) }.readUtf8()

    @Test fun omniShowsOnlyOnceItIsOpenToThisAccount() {
        val open = ask(200, """{"engines":[{"id":"rhobear-omni","title":"RHOBEAR Omni"}],"price":{"line":"…"}}""") { models() }
        assertEquals(listOf(RhoVoiceModel(id = "rhobear-omni", name = "RHOBEAR Omni")), open)
        assertTrue(RhoVoiceCatalog.offersOmni(open.orEmpty()))
        assertEquals("https://api.rhobear.ai/v1/voice/models", asked.single().url.toString())
        assertEquals("Bearer tok", asked.single().header("Authorization"))
        for (status in listOf(401, 403, 404, 500)) assertEquals("$status", emptyList<RhoVoiceModel>(), ask(status, "{}") { models() })
        assertNull("An answer nobody can read says nothing", ask(200, "<html>") { models() })
        asked.clear()
        assertEquals(emptyList<RhoVoiceModel>(), ask(200, "{}", account = null) { models() })
        assertTrue("Signed out, nothing is asked", asked.isEmpty())
    }

    @Test fun aVoiceNamesWhoSpokeIt() {
        assertEquals(
            listOf(RhoVoice(id = "alba", name = "Alba", credit = "Alba, CC BY 4.0"), RhoVoice(id = "carl")),
            ask(200, """{"voices":[{"id":"alba","title":"Alba","credit":"Alba, CC BY 4.0"},{"id":"carl"}]}""") { voices() },
        )
    }

    private val way = """{"session":{"id":"u1","expires_at":1798092000},"transport":{"type":"livekit","url":"wss://r","token":"t","room":"call-u1"},"identity":"caller-u1","maxSeconds":7200}"""

    @Test fun aCallOpensThroughLiveKitAndComesBackByItsID() {
        val request = RhoVoiceSessionRequest(voice = "alba", tools = listOf("chats.list"))
        val session = ask(201, way) { createSession(request) }
        assertEquals(RhoVoiceSession("u1", "wss://r", "t"), session)
        assertFalse("The way in stays out of every log", session.toString().contains("wss") || session.toString().contains("t,"))
        assertEquals("""{"engine":"rhobear-omni","transport":"livekit","voice":"alba","tools":["chats.list"]}""", sent(asked.single()))
        ask(200, way) { resumeSession("u1") }
        ask(200, "{}") { endSession("u1") }
        assertEquals(listOf("/v1/voice/session", "/v1/voice/session/u1/resume", "/v1/voice/session/u1/end"), asked.map { it.url.encodedPath })
        assertEquals(listOf("POST", "POST", "POST"), asked.map { it.method })
    }

    @Test fun aRefusalKeepsRhobearsOwnSentence() {
        fun refusal(status: Int, body: String, account: RhobearAccount? = RhobearAccount("tok"), block: suspend RhoVoiceCatalogClient.() -> Unit): RhoVoiceError =
            try { ask(status, body, account, block); throw AssertionError("Expected a refusal") } catch (error: RhoVoiceError) { error }
        val open: suspend RhoVoiceCatalogClient.() -> Unit = { createSession(RhoVoiceSessionRequest()) }
        assertTrue(refusal(200, way, account = null, block = open) is RhoVoiceError.SignIn)
        assertTrue(refusal(401, "{}", block = open) is RhoVoiceError.SignIn)
        assertTrue(refusal(404, "", block = open) is RhoVoiceError.NotOpen)
        assertEquals(
            RhoVoiceError.Rejected(429, "Many people are talking right now. Try again in a minute."),
            refusal(429, """{"error":{"code":"busy","message":"Many people are talking right now. Try again in a minute."}}""", block = open),
        )
        assertTrue((refusal(410, """{"error":{"code":"call_over","message":"Over."}}""") { resumeSession("u1") } as RhoVoiceError.Rejected).isOver)
        assertEquals(RhoVoiceError.InvalidResponse, refusal(201, way.replace("livekit", "websocket"), block = open))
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
