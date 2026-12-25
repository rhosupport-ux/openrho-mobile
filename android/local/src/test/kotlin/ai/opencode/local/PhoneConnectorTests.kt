package ai.opencode.local

import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import ai.opencode.core.testing.TestIsolationRule
import java.util.UUID
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** One MCP server, reached over real HTTP on 127.0.0.1. */
class PhoneConnectorTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun tool(name: String, onlyReads: Boolean = false) =
        PhoneConnectorTool(name, "$name does a thing.", buildJsonObject { put("type", "object") }, onlyReads)

    private fun test(block: suspend () -> Unit) = runBlocking { withTimeout(30_000) { block() } }

    @Test fun listReadsEveryPage() = test {
        val server = TinyMcpServer(tools = listOf(tool("search", onlyReads = true), tool("read"), tool("send")), pageSize = 2)
        try {
            val connector = PhoneConnector(server.address, "Test", "1")
            val tools = connector.list()
            assertEquals(listOf("search", "read", "send"), tools.map { it.name })
            assertEquals(true, tools.first().onlyReads)
            connector.close()
        } finally {
            server.close()
        }
    }

    @Test fun aCallComesBackWithTheToolsWords() = test {
        val server = TinyMcpServer(tools = listOf(tool("search")))
        try {
            val connector = PhoneConnector(server.address, "Test", "1")
            val search = connector.list().first()
            assertEquals("42", connector.tool(search).run("{\"q\":\"x\"}"))
            connector.close()
        } finally {
            server.close()
        }
    }

    @Test fun aToolThatMistakesSaysSo() = test {
        val server = TinyMcpServer(tools = listOf(tool("broken")))
        try {
            val connector = PhoneConnector(server.address, "Test", "1")
            val broken = connector.list().first()
            assertEquals("The tool reports a mistake: It broke.", connector.tool(broken).run("{}"))
            connector.close()
        } finally {
            server.close()
        }
    }

    @Test fun aServerThatWantsASignInSaysSo() = test {
        val server = TinyMcpServer(locked = true)
        try {
            val connector = PhoneConnector(
                address = server.address,
                appName = "Test",
                appVersion = "1",
                signIn = PhoneSignIn(keptAs = "test-signin-${UUID.randomUUID()}", page = null),
            )
            val error = runCatching { connector.list() }.exceptionOrNull()
            assertEquals(PhoneConnectorError.SignInNeeded, error)
        } finally {
            server.close()
        }
    }

    @Test fun aRedirectElsewhereLosesTheKey() = test {
        val target = TinyMcpServer(tools = listOf(tool("search")))
        val redirect = TinyMcpServer(redirectTo = target.address)
        try {
            val connector = PhoneConnector(
                address = redirect.address,
                appName = "Test",
                appVersion = "1",
                headers = { mapOf("Authorization" to "Bearer secret") },
            )
            assertEquals(listOf("search"), connector.list().map { it.name })
            assertEquals("Bearer secret", redirect.seen.first { it.method == "POST" }.authorization)
            assertNull("Another host gets no key", target.seen.first { it.method == "POST" }.authorization)
            assertTrue(target.seen.isNotEmpty())
            connector.close()
        } finally {
            redirect.close()
            target.close()
        }
    }

    @Test fun aServerThatForgotUsIsAskedAnew() = test {
        val server = TinyMcpServer(tools = listOf(tool("search")))
        try {
            val connector = PhoneConnector(server.address, "Test", "1")
            val search = connector.tool(connector.list().first())
            server.forgot = true
            runCatching { search.run("{}") }
            assertEquals("42", search.run("{}"))
            connector.close()
        } finally {
            server.close()
        }
    }

    @Test fun aSignInThatEndsInTheMiddleOfAChatSaysSo() = test {
        val server = TinyMcpServer(tools = listOf(tool("search")))
        try {
            val connector = PhoneConnector(
                server.address, "Test", "1", signIn = PhoneSignIn(keptAs = "test-signin-${UUID.randomUUID()}", page = null),
            )
            val search = connector.tool(connector.list().first())
            server.locked = true
            assertTrue(search.run("{}").startsWith("This connector needs a new sign-in."))
            server.locked = false
            assertEquals("42", search.run("{}"))
            connector.close()
        } finally {
            server.close()
        }
    }

    private suspend fun renewed(status: Int): Pair<Throwable?, String?> {
        val server = TinyMcpServer(tokenStatus = status)
        try {
            val name = "test-signin-${UUID.randomUUID()}"
            val kept = shared(SharedKey.keychain<String?>(name, null))
            val old = PhoneSignInTokens(
                access = "old", refresh = "again", expiresAt = 1, clientId = "me",
                tokenEndpoint = "http://127.0.0.1:${server.port}/token", resource = server.address,
            )
            kept.set(Json.encodeToString(PhoneSignInTokens.serializer(), old))
            val auth = PhoneConnectorAuth(server.address.toHttpUrl(), PhoneSignIn(keptAs = name), OkHttpClient())
            return runCatching { auth.currentToken() }.exceptionOrNull() to kept.value
        } finally {
            server.close()
        }
    }

    @Test fun aServerInTroubleDoesNotSignThePersonOut() = test {
        val (error, kept) = renewed(500)
        assertEquals(PhoneConnectorError.NoAnswer, error)
        assertTrue(kept != null)
        assertNull("A refused sign-in is over", renewed(400).second)
    }

    @Test fun onlySafeAddressesAreFollowed() {
        val typed = "https://mcp.example.com/mcp".toHttpUrl()
        for (good in listOf("https://mcp.example.com/other", "https://login.example.org/", "https://mcp.example.com:8443/"))
            assertTrue(good, reachable(good.toHttpUrl(), typed))
        for (bad in listOf(
            "http://mcp.example.com/mcp", "http://login.example.org/", "http://127.0.0.1:4096/", "https://localhost/", "https://192.168.1.1/",
            "https://router.local/", "https://[::1]/", "https://[fd00::1]/",
        )) assertFalse(bad, reachable(bad.toHttpUrl(), typed))
        assertTrue(reachable("http://127.0.0.1:2/".toHttpUrl(), "http://127.0.0.1:1/mcp".toHttpUrl()))
        assertTrue(reachable("https://192.168.1.5/login".toHttpUrl(), "https://192.168.1.5/mcp".toHttpUrl()))
    }

    @Test fun aWrongStateIsRefused() {
        assertEquals("abc", returnedCode("http://127.0.0.1:1/return?code=abc&state=right", "right"))
        assertEquals(
            PhoneConnectorError.SignInClosed,
            runCatching { returnedCode("http://127.0.0.1:1/return?code=abc&state=wrong", "right") }.exceptionOrNull(),
        )
        assertEquals(
            PhoneConnectorError.SignInClosed,
            runCatching { returnedCode("http://127.0.0.1:1/return?error=access_denied&state=right", "right") }.exceptionOrNull(),
        )
    }
}