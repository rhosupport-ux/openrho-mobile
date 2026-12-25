package ai.opencode.local

import ai.opencode.core.testing.TestIsolationRule
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** The way back from a sign-in page (the iOS SignInReturn tests, by name). */
class SignInReturnTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test fun theAnswerComesBackToThePhone() = runBlocking {
        val door = SignInReturn()
        try {
            assertTrue(door.address.startsWith("http://127.0.0.1:"))
            val root = door.address.substringBefore("/return")
            val icon = get("$root/favicon.ico")
            assertEquals(404, icon.first)
            val answer = async(Dispatchers.IO) { door.answer() }
            val page = get(door.address + "?code=abc&state=xyz")
            assertEquals(200, page.first)
            assertTrue(page.second.contains("You can go back"))
            assertEquals(door.address + "?code=abc&state=xyz", answer.await())
        } finally {
            door.close()
        }
    }

    /** A browser opens a line ahead of time and says nothing on it. */
    @Test fun aSilentLineDoesNotHoldUpTheAnswer() = runBlocking {
        val door = SignInReturn()
        try {
            java.net.Socket("127.0.0.1", java.net.URI(door.address).port).use {
                val page = async(Dispatchers.IO) { get(door.address + "?code=abc&state=xyz") }
                assertEquals(door.address + "?code=abc&state=xyz", withTimeout(5_000) { door.answer() })
                assertEquals(200, page.await().first)
            }
        } finally {
            door.close()
        }
    }

    @Test fun onlyTheSignInsAnswerCounts() {
        assertEquals("code=1&state=2", SignInReturn.query("GET /return?code=1&state=2 HTTP/1.1\r\nHost: x\r\n\r\n"))
        assertEquals("error=access_denied", SignInReturn.query("GET /return?error=access_denied HTTP/1.1\r\n"))
        assertNull(SignInReturn.query("GET /return?other=1 HTTP/1.1\r\n"))
        assertNull(SignInReturn.query("POST /return?code=1 HTTP/1.1\r\n"))
        assertNull(SignInReturn.query("GET /favicon.ico HTTP/1.1\r\n"))
        assertNull(SignInReturn.query(""))
    }

    private fun get(url: String): Pair<Int, String> {
        val connection = URL(url).openConnection() as HttpURLConnection
        return try {
            connection.requestMethod = "GET"
            val code = connection.responseCode
            val stream = if (code < 400) connection.inputStream else connection.errorStream
            code to stream?.bufferedReader()?.use { it.readText() }.orEmpty()
        } finally {
            connection.disconnect()
        }
    }
}