package ai.opencode.server.rhobear

import ai.opencode.core.sharing.ThinkingView
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.live.requestHealth
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import java.time.Instant

/** Signing in to RHOBEAR and listing the account's servers ("Your servers"), as the phone sends it. */
class RhobearAccountTests {
    @get:Rule val isolation = TestIsolationRule()

    private suspend fun <T> withFixture(fixture: WireFixture, block: suspend (RhobearAccountClient) -> T): T =
        try { block(RhobearAccountClient(baseURL = fixture.url, phoneName = "Pixel 7")) } finally { fixture.close() }

    private suspend fun expectError(block: suspend () -> Unit): RhobearAccountError {
        try {
            block()
        } catch (error: RhobearAccountError) {
            return error
        }
        fail("Expected a RhobearAccountError")
        throw AssertionError()
    }

    private val account = RhobearAccount(token = "rho_session_1", email = "me@example.com", signedInWith = "apple")

    @Test
    fun theSheetOffersOnlyWhatTheCloudHasSwitchedOn() = runTest {
        withFixture(WireFixture { Reply.Json(200, """{"enabled":true,"methods":["google","email","github","apple"]}""") }) { client ->
            assertEquals(listOf("google", "email", "github", "apple"), client.options())
        }
        withFixture(WireFixture { Reply.Json(200, """{"enabled":false,"methods":["google"]}""") }) { client ->
            assertEquals(emptyList<String>(), client.options())
        }
    }

    @Test
    fun startAsksForOpenRhosOwnReturn() = runTest {
        val fixture = WireFixture { Reply.Json(200, """{"handoff":"rho_app_hand_openrho.h1","secret":"rho_app_secret_s1","method":"apple","url":"https://auth.example/auth/apple/start?x=1"}""") }
        withFixture(fixture) { client ->
            val started = client.start("apple")
            assertEquals(RhobearAccountClient.Started("rho_app_hand_openrho.h1", "rho_app_secret_s1", "https://auth.example/auth/apple/start?x=1"), started)
            val request = fixture.requests.single()
            assertEquals("POST /v1/auth/rhobear/start", request.route)
            assertEquals("apple", request.json()["method"]?.jsonPrimitive?.content)
            assertEquals("openrho", request.json()["returnTo"]?.jsonPrimitive?.content)
            assertEquals("Pixel 7", request.json()["label"]?.jsonPrimitive?.content)
            assertNull("no account token before sign-in", request.header("Authorization"))
        }
    }

    @Test
    fun theServersItBoughtAndThisPhonesKeyOnThem() = runTest {
        var answer = Reply.Json(200, """{"keys":[],"servers":[{"id":"s1","name":"Shop","host":"192.0.2.7","port":22,"user":"space","hostKeys":["SHA256:a","SHA256:b"],"ssh":"open"},{"id":"s2","name":"New","host":null}]}""")
        val fixture = WireFixture { answer }
        withFixture(fixture) { client ->
            assertEquals(
                listOf(RhobearServer("s1", "Shop", "192.0.2.7", 22, "space", listOf("SHA256:a", "SHA256:b")), RhobearServer("s2", "New")),
                client.servers(account),
            )
            answer = Reply.Json(200, """{"keys":[]}""")
            assertEquals("a cloud that doesn't list them yet", emptyList<RhobearServer>(), client.servers(account))
            answer = Reply.Json(201, """{"id":"k1","servers":[{"id":"s1","keys":"on_server","ssh":"open"},{"id":"s2","keys":"offline"}]}""")
            assertEquals(mapOf("s1" to "on_server", "s2" to "offline"), client.letIn(account, "ecdsa-sha2-nistp256 AAAA openrho-phone"))
            val request = fixture.requests.last()
            assertEquals("POST /v1/account/ssh-keys", request.route)
            assertEquals("ecdsa-sha2-nistp256 AAAA openrho-phone", request.json()["publicKey"]?.jsonPrimitive?.content)
            assertEquals("Pixel 7", request.json()["label"]?.jsonPrimitive?.content)
            answer = Reply.Json(409, """{"error":"ssh_key_exists"}""")
            assertEquals(emptyMap<String, String>(), client.letIn(account, "ecdsa-sha2-nistp256 AAAA openrho-phone"))
            answer = Reply.Json(409, """{"error":"too_many_ssh_keys"}""")
            assertEquals("too_many_ssh_keys", expectError { client.letIn(account, "ecdsa-sha2-nistp256 BBBB openrho-phone") }.code)
        }
    }

    @Test
    fun oneComputerSaysWhyItIsAway() = runTest {
        var machine = ""
        val fixture = WireFixture { Reply.Json(200, "{\"machine\":$machine}") }
        withFixture(fixture) { client ->
            val server = client.server(RhobearMachine(id = "m1", name = "Studio"), account)
            suspend fun absence(fields: String): ServerAbsence? {
                machine = "{\"id\":\"m1\",\"name\":\"S\",$fields}"
                return client.machine(server).absence
            }
            val at = "\"lastSeenAt\":\"2026-12-23T06:00:00.000Z\""
            val seen = Instant.parse("2026-12-23T06:00:00Z")
            assertEquals(ServerAbsence(ServerAbsence.Reason.Closed, seen), absence("\"online\":false,\"away\":\"closed\",$at"))
            assertEquals(ServerAbsence(ServerAbsence.Reason.SwitchedOff, seen), absence("\"online\":false,\"away\":\"switched_off\",$at"))
            assertEquals(ServerAbsence(ServerAbsence.Reason.Lost, seen), absence("\"online\":false,\"away\":\"lost\",$at"))
            // An older OpenRho never says why, and a reason this app doesn't know is no reason.
            assertEquals(ServerAbsence(ServerAbsence.Reason.NotConnected), absence("\"online\":false,\"away\":null"))
            assertEquals(ServerAbsence(ServerAbsence.Reason.NotConnected), absence("\"online\":false,\"away\":\"moved\""))
            assertNull(absence("\"online\":true,\"away\":\"closed\",$at"))
            assertTrue(fixture.requests.all { it.route == "GET /v1/machines/m1" && it.header("Authorization") == "Bearer rho_session_1" })
        }
    }

    @Test
    fun creditIsWhatTheCloudSaysAndNeverAGuess() = runTest {
        var answer = Reply.Json(200, """{"balanceUsd":4.209,"voice":{"subscribed":false}}""")
        val fixture = WireFixture { answer }
        withFixture(fixture) { client ->
            assertEquals(4.209, client.credit(account), 0.0)
            assertEquals("GET /v1/inference/credit", fixture.requests.single().route)
            assertEquals("Bearer rho_session_1", fixture.requests.single().header("Authorization"))
            for (odd in listOf("""{}""", """{"balanceUsd":null}""", """{"balanceUsd":-1}""")) {
                answer = Reply.Json(200, odd)
                assertEquals(odd, "malformed_answer", expectError { client.credit(account) }.code)
            }
            answer = Reply.Json(401, """{"error":"unauthorized"}""")
            assertTrue(expectError { client.credit(account) }.isSignedOut)
        }
    }

    @Test
    fun anEmailedLinkSendsTheAddressAndOpensNothing() = runTest {
        val fixture = WireFixture { Reply.Json(200, """{"handoff":"rho_app_hand_openrho.h2","secret":"rho_app_secret_s2","method":"email","sent":true}""") }
        withFixture(fixture) { client ->
            val started = client.start("email", email = "me@example.com")
            assertNull(started.url)
            assertEquals("me@example.com", fixture.requests.single().json()["email"]?.jsonPrimitive?.content)
        }
    }

    @Test
    fun theBrowserComesBackOnOpenRhosLink() {
        assertEquals(
            RhobearAccountClient.Callback.Done(handoff = "rho_app_hand_openrho.h1", code = "rho_app_code_c1"),
            RhobearAccountClient.callback("openrho://auth/done?handoff=rho_app_hand_openrho.h1&code=rho_app_code_c1"),
        )
        assertEquals(RhobearAccountClient.Callback.Failed("expired", "h"), RhobearAccountClient.callback("openrho://auth/done?handoff=h&error=expired"))
        assertEquals(RhobearAccountClient.Callback.Failed("not_finished", "h"), RhobearAccountClient.callback("openrho://auth/done?handoff=h"))
        assertEquals(RhobearAccountClient.Callback.Failed("expired", null), RhobearAccountClient.callback("openrho://auth/done?error=expired"))
        for (other in listOf("opencode://auth/done?handoff=h&code=c", "openrho://pair?code=c", "https://auth/done?handoff=h&code=c", "not a link")) {
            assertNull(other, RhobearAccountClient.callback(other))
        }
    }

    @Test
    fun finishProvesThisPhoneStartedItAndKeepsTheSession() = runTest {
        val fixture = WireFixture { Reply.Json(200, """{"accessToken":"rho_session_1","accountId":"acc_1","signedInWith":"apple","email":"me@example.com","plan":"free"}""") }
        withFixture(fixture) { client ->
            assertEquals(account, client.finish(handoff = "h1", code = "c1", secret = "s1"))
            val body = fixture.requests.single().json()
            assertEquals("POST /v1/auth/rhobear/finish", fixture.requests.single().route)
            assertEquals(listOf("h1", "c1", "s1"), listOf("handoff", "code", "secret").map { body[it]?.jsonPrimitive?.content })
        }
    }

    @Test
    fun aRefusedSignInSaysWhy() = runTest {
        withFixture(WireFixture { Reply.Json(400, """{"error":"sign_in_not_finished"}""") }) { client ->
            val error = expectError { client.finish(handoff = "h1", code = "c1", secret = "wrong") }
            assertEquals("sign_in_not_finished", error.code)
            assertEquals(400, error.status)
        }
    }

    @Test
    fun yourServersAreTheAccountsMachines() = runTest {
        val fixture = WireFixture {
            Reply.Json(200, """{"machines":[
                {"id":"6f1c1a52-0000-4000-8000-000000000001","name":"Studio","os":"linux","harnesses":[],"version":"2.5.4","createdAt":"2026-12-19T10:00:00.000Z","lastSeenAt":"2026-12-20T08:00:00.000Z","online":true},
                {"id":"6f1c1a52-0000-4000-8000-000000000002","name":"Laptop","os":"windows","harnesses":["claude"],"version":null,"createdAt":"2026-12-18T10:00:00.000Z","lastSeenAt":null,"online":false}
            ]}""")
        }
        withFixture(fixture) { client ->
            val machines = client.machines(account)
            assertEquals(listOf("Studio" to true, "Laptop" to false), machines.map { it.name to it.online })
            assertEquals("linux", machines.first().os)
            val request = fixture.requests.single()
            assertEquals("GET /v1/machines", request.route)
            assertEquals("Bearer rho_session_1", request.header("Authorization"))
        }
    }

    @Test
    fun anAnswerInAShapeWeDontKnowIsMalformed() = runTest {
        for (body in listOf("""{"machines":"bad"}""", """{"machines":[{"name":"no id"}]}""", """{}""", """not json""")) {
            withFixture(WireFixture { Reply.Json(200, body) }) { client ->
                assertEquals(body, "malformed_answer", expectError { client.machines(account) }.code)
            }
        }
    }

    @Test
    fun aSessionEndedElsewhereSaysSo() = runTest {
        withFixture(WireFixture { Reply.Json(401, """{"error":"unauthorized"}""") }) { client ->
            val error = expectError { client.machines(account) }
            assertEquals(401, error.status)
            assertTrue(error.isSignedOut)
        }
    }

    @Test
    fun aSignedInServerIsTheRelayAddressWithTheSessionNotAPassword() {
        val client = RhobearAccountClient(baseURL = "https://api.example")
        val machine = RhobearMachine(id = "6f1c1a52-0000-4000-8000-000000000001", name = "Studio", online = true)
        val server = client.server(machine, account)
        assertEquals("https://api.example/v1/machines/6f1c1a52-0000-4000-8000-000000000001/c", server.url)
        assertEquals("Studio", server.name)
        assertNull("no Basic credentials", server.basicAuthorization)
        val request = server.authorize(Request.Builder().url("${server.url}/api/info")).build()
        assertEquals("Bearer rho_session_1", request.header("Authorization"))
        // A new session for the same machine replaces the saved entry instead of adding another.
        assertTrue(client.server(machine, account.copy(token = "rho_session_2")).supersedes(server))
        assertTrue(RhobearAccountClient.isSignedInServer(server))
        // An id is one segment: it can't climb out of /v1/machines.
        assertEquals("https://api.example/v1/machines/..%2Fauth/c", client.server(machine.copy(id = "../auth"), account).url)
        assertTrue(!RhobearAccountClient.isSignedInServer(server.copy(headers = emptyList(), password = "secret")))
    }

    /** What the app does next with a tapped computer: its first check must reach that computer, not the cloud's own API. */
    @Test
    fun aSignedInComputersFirstCheckGoesThroughTheRelay() = runTest {
        val fixture = WireFixture { Reply.Json(200, """{"version":"2.5.6","pid":7,"urls":["http://192.168.1.9:4096"]}""") }
        withFixture(fixture) { client ->
            requestHealth(client.server(RhobearMachine(id = "m1", name = "Studio", online = true), account))
            assertEquals(listOf("GET /v1/machines/m1/c/api/info"), fixture.requests.map { it.route })
            assertEquals("Bearer rho_session_1", fixture.requests.single().header("Authorization"))
        }
    }

    @Test
    fun theThinkingChoiceIsReadFromTheAccountAndSentToIt() = runTest {
        var stored = """{"settings":{"theme":"dark"},"version":3}"""
        var conflicts = 0
        val fixture = WireFixture { request ->
            if (request.route.startsWith("PATCH")) {
                if (conflicts-- > 0) return@WireFixture Reply.Json(409, """{"conflict":true,"settings":{},"version":9}""")
                stored = """{"settings":{"thinking":"open"},"version":4}"""
            }
            Reply.Json(200, stored)
        }
        withFixture(fixture) { client ->
            val account = RhobearAccount("rho_session_1")
            assertNull("never chosen", client.syncThinking(account, unsent = null))
            assertEquals(ThinkingView.Open, client.syncThinking(account, unsent = ThinkingView.Open))
            val sent = fixture.requests.last()
            assertEquals("PATCH /v1/account/settings", sent.route)
            assertEquals("""{"version":3,"settings":{"thinking":"open"}}""", sent.json().toString())
            assertEquals("already there: nothing more is sent", ThinkingView.Open, client.syncThinking(account, unsent = ThinkingView.Open))
            assertEquals(4, fixture.requests.size)

            stored = """{"settings":{},"version":9}"""
            conflicts = 1
            assertEquals("another device wrote first: read again, then sent", ThinkingView.Open, client.syncThinking(account, unsent = ThinkingView.Open))
        }
    }

    @Test
    fun signingOutEndsTheSessionItIsAskedWithOnTheListOrNot() = runTest {
        val fixture = WireFixture { Reply.Json(200, """{"ok":true}""") }
        withFixture(fixture) { client ->
            client.signOut(account)
            assertEquals(listOf("POST /v1/auth/devices/sign-out"), fixture.requests.map { it.route })
            assertEquals("Bearer rho_session_1", fixture.requests.single().header("Authorization"))
        }
    }

    @Test
    fun aSignOutTheCloudDidNotConfirmFails() = runTest {
        for (reply in listOf(Reply.Json(503, """{"error":"unavailable"}"""), Reply.Json(200, "{}"), Reply.Json(200, "<html>"))) {
            withFixture(WireFixture { reply }) { client -> assertTrue(runCatching { client.signOut(account) }.exceptionOrNull() is RhobearAccountError) }
        }
    }
}
