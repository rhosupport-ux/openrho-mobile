package ai.opencode.server.keydoor

import ai.opencode.core.sharing.shared
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.keydoor.KeyDoorError.Reason
import ai.opencode.server.live.perform
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import java.util.Base64

/** What the phone sends to the key door, and which requests carry its proof. */
class KeyDoorWireTests {
    @get:Rule val isolation = TestIsolationRule()

    private val computer = KeyDoorKeys.fresh()
    private val nonce = KeyDoor.random32()
    private val door = KeyDoor.random32()
    private val refused = Reply.Json(403, """{"_tag":"ForbiddenError","message":"Not let in"}""")
    private val lock = Reply.Json(200, """{"computerKey":"${computer.publicKey}","door":"$door","at":1800000000000}""")

    private fun WireFixture.away() = OpenCodeServer(url = "$url/v1/machines/m1/c", username = "", password = "", name = "Desk")
    private fun letIn() = shared(ServerSharedKeys.keyDoor).set(KeyDoorKeys.fresh().copy(computers = listOf(computer.publicKey)))
    private val client = KeyDoorClient.liveValue

    private suspend fun reason(block: suspend () -> Unit): Reason {
        try { block() } catch (error: KeyDoorError) { return error.reason }
        fail("Expected a KeyDoorError")
        throw AssertionError()
    }

    private suspend fun <T> withFixture(fixture: WireFixture, block: suspend (WireFixture) -> T): T =
        try { block(fixture) } finally { fixture.close() }

    /** The bound parts of a request's proof. */
    private fun WireFixture.Request.proof() = header(KeyDoor.ASK_HEADER)?.let {
        Json.parseToJsonElement(Base64.getUrlDecoder().decode(it).decodeToString()).jsonObject
    }

    @Test
    fun theDigitsAreShownAndNothingIsSavedYet() = runTest {
        withFixture(WireFixture { request ->
            when (request.route) {
                "POST /v1/machines/m1/c/api/experimental/key-door/start" -> Reply.Json(200, """{"commitment":"${KeyDoor.commit(computer.publicKey, nonce)}"}""")
                "POST /v1/machines/m1/c/api/experimental/key-door/offer" -> Reply.Json(200, """{"computerKey":"${computer.publicKey}","computerNonce":"$nonce"}""")
                else -> Reply.status(404)
            }
        }) { fixture ->
            val meeting = client.meet(fixture.away(), "Phone")
            assertEquals(KeyDoor.digits(KeyDoor.Reveal(computer.publicKey, nonce), meeting.opening.hello), meeting.digits)
            assertNull(shared(ServerSharedKeys.keyDoor).value)
            assertNull("no proof without a scan", fixture.requests.last().json()["proof"])
        }
    }

    @Test
    fun aCloudThatSwapsTheKeyOrSaysYesItselfGetsNowhere() = runTest {
        val cloud = KeyDoorKeys.fresh()
        withFixture(WireFixture { request ->
            if (request.path.endsWith("/start")) Reply.Json(200, """{"commitment":"${KeyDoor.commit(computer.publicKey, nonce)}"}""")
            else Reply.Json(200, """{"computerKey":"${cloud.publicKey}","computerNonce":"$nonce","proof":"${KeyDoor.random32()}"}""")
        }) { fixture ->
            assertEquals(Reason.NotThatComputer, reason { client.meet(fixture.away(), "Phone") })
            val code = requireNotNull(KeyDoor.scanned("openrho://door?k=${computer.publicKey}&s=${KeyDoor.random32()}"))
            assertEquals(Reason.NotThatComputer, reason { client.scan(fixture.away(), code, "Phone") })
        }
    }

    @Test
    fun aScanWithoutTheComputersProofFailsAndNeverTurnsIntoDigits() = runTest {
        val code = requireNotNull(KeyDoor.scanned("openrho://door?k=${computer.publicKey}&s=${KeyDoor.random32()}"))
        // A relay strips the proof to push the person to the typed way.
        withFixture(WireFixture { Reply.Json(200, """{"computerKey":"${computer.publicKey}","computerNonce":"$nonce"}""") }) { fixture ->
            assertEquals(Reason.NotThatComputer, reason { client.scan(fixture.away(), code, "Phone") })
            assertEquals("nothing else is asked for", listOf("offer"), fixture.requests.map { it.path.substringAfterLast("/") })
            assertNull(shared(ServerSharedKeys.keyDoor).value)
        }
    }

    @Test
    fun aScannedCodeGivesTheKeysToSave() = runTest {
        val code = requireNotNull(KeyDoor.scanned("openrho://door?k=${computer.publicKey}&s=${KeyDoor.random32()}"))
        withFixture(WireFixture { request ->
            val hello = Json.decodeFromString(KeyDoor.Hello.serializer(), request.bodyText)
            assertEquals(KeyDoor.scanProof(code, hello), hello.proof)
            assertFalse("the secret stays on the phone", request.bodyText.contains(code.secret))
            Reply.Json(200, """{"computerKey":"${computer.publicKey}","computerNonce":"$nonce","proof":"${KeyDoor.scanAnswer(code, hello)}"}""")
        }) { fixture ->
            assertEquals(listOf(computer.publicKey), client.scan(fixture.away(), code, "Phone").computers)
        }
    }

    @Test
    fun eachRefusalSaysItsOwnReason() = runTest {
        withFixture(WireFixture { refused }) { assertEquals(Reason.Closed, reason { client.meet(it.away(), "Phone") }) }
        withFixture(WireFixture { Reply.Json(403, """{"error":"machine_scope"}""") }) { assertEquals(Reason.Unsupported, reason { client.meet(it.away(), "Phone") }) }
        withFixture(WireFixture { Reply.status(404) }) { assertEquals(Reason.Unsupported, reason { client.meet(it.server, "Phone") }) }
        val add = KeyDoor.Request.Add(KeyDoor.Provider.OpenAI, "sk-test-SYNTHETIC")
        withFixture(WireFixture { refused }) { assertEquals("never let in", Reason.NotLetIn, reason { client.send(it.away(), add) }) }
        letIn()
        for ((kind, expected) in listOf("key_gone" to Reason.KeyGone, "key_format" to Reason.KeyFormat, "key_refused" to Reason.KeyRefused, "provider_unknown" to Reason.KeyRefused)) {
            withFixture(WireFixture { if (it.path.endsWith("/lock")) lock else Reply.Json(400, """{"_tag":"InvalidRequestError","message":"m","kind":"$kind"}""") }) {
                assertEquals(expected, reason { client.send(it.away(), add) })
            }
        }
    }

    @Test
    fun aKeyIsSentSealedOnceAndOnlyToAComputerThatLetThisPhoneIn() = runTest {
        letIn()
        val add = KeyDoor.Request.Add(KeyDoor.Provider.OpenAI, "sk-test-SYNTHETIC")
        withFixture(WireFixture { if (it.path.endsWith("/lock")) lock else Reply.status(204) }) { fixture ->
            client.send(fixture.away(), add)
            assertEquals(listOf("lock", "send"), fixture.requests.map { it.path.substringAfterLast("/") })
            assertFalse(fixture.requests.any { it.bodyText.contains("SYNTHETIC") })
        }
        withFixture(WireFixture { if (it.path.endsWith("/lock")) lock else Reply.status(204) }) { fixture ->
            client.arrive(fixture.away())
            assertEquals("ask", fixture.requests.last().json()["action"]?.jsonPrimitive?.content)
        }
        // Another key in the lock's place: nothing is sent at all.
        val other = Reply.Json(200, """{"computerKey":"${KeyDoorKeys.fresh().publicKey}","door":"$door","at":1}""")
        withFixture(WireFixture { if (it.path.endsWith("/lock")) other else Reply.status(204) }) { fixture ->
            assertEquals(Reason.NotLetIn, reason { client.send(fixture.away(), add) })
            assertEquals(listOf("lock"), fixture.requests.map { it.path.substringAfterLast("/") })
        }
    }

    @Test
    fun fromAwayTheListsCarryAProofForThatOneRequest() = runTest {
        letIn()
        withFixture(WireFixture { if (it.path.endsWith("/lock")) lock else Reply.Json(200, "{}") }) { fixture ->
            val away = fixture.away()
            perform("/api/skill", listOf("location[directory]" to "/home/me"), server = away)
            perform("/api/mcp", server = away)
            perform("/api/experimental/mcp/search/connect", method = "POST", server = away)
            perform("/api/experimental/skill/review/turn", method = "POST", body = """{"on":false}""".encodeToByteArray(), server = away)
            perform("/api/vcs/pull-request", listOf("state" to "all"), server = away)
            perform("/api/experimental/push/device/an-id", method = "PUT", body = "{}".encodeToByteArray(), server = away)
            perform("/api/experimental/push/device/an-id", method = "DELETE", server = away)
            perform("/api/vcs/pushed", server = away)
            perform("/api/experimental/mcp/search/may", method = "PUT", body = "{}".encodeToByteArray(), server = away)
            perform("/api/experimental/automation", server = away)
            perform("/api/experimental/automation/aut_1/pause", method = "POST", server = away)
            perform("/api/experimental/automation/aut_1/resume", method = "POST", server = away)
            perform("/api/experimental/automation/aut_1", method = "DELETE", server = away)
            perform("/api/session", server = away)
            perform("/api/vcs/status", server = away)
            val asked = fixture.requests.filterNot { it.path.endsWith("/lock") }
            val proofs = asked.take(13).map { it.header(KeyDoor.ASK_HEADER) }
            for (request in asked.take(13)) {
                assertEquals(request.path, "ask", request.proof()?.get("action")?.jsonPrimitive?.content)
            }
            assertEquals("each its own", 13, proofs.toSet().size)
            for (request in asked.drop(13)) assertNull("other requests need none", request.header(KeyDoor.ASK_HEADER))
            assertEquals("one lock for all of them", 1, fixture.requests.count { it.path.endsWith("/lock") })
            // At home the computer knows the phone by its own password.
            perform("/api/mcp", server = fixture.server)
            assertNull(fixture.requests.last().header(KeyDoor.ASK_HEADER))
        }
    }

    @Test
    fun aRestartedComputerIsAskedAgainOnceAndAPhoneOffTheListIsToldSo() = runTest {
        letIn()
        var answers = 0
        withFixture(WireFixture {
            if (it.path.endsWith("/lock")) lock
            else if (answers++ == 0) Reply.Json(403, """{"error":"phone_not_let_in"}""") else Reply.Json(200, "{}")
        }) { fixture ->
            perform("/api/mcp", server = fixture.away())
            assertEquals(listOf("lock", "mcp", "lock", "mcp"), fixture.requests.map { it.path.substringAfterLast("/") })
        }
        withFixture(WireFixture { if (it.path.endsWith("/lock")) refused else Reply.Json(403, """{"error":"phone_not_let_in"}""") }) { fixture ->
            try {
                perform("/api/mcp", server = fixture.away())
                fail("Expected a refusal")
            } catch (error: OpenCodeClientError) {
                assertTrue(error.isPhoneNotLetIn)
            }
            assertEquals(1, fixture.requests.count { it.path.endsWith("/mcp") })
        }
    }
}
