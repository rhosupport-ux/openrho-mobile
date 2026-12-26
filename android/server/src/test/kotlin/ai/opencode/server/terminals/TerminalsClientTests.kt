package ai.opencode.server.terminals

import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import java.util.Base64
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.withContext
import ai.opencode.server.retry.RetryPolicy
import ai.opencode.core.dependencies.Clock
import ai.opencode.server.retry.NetworkRetry
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class TerminalsClientTests {
    private val client get() = TerminalsClient.liveValue
    private val tile = """{"key":"tmux:claude-a","id":"pty_1","name":"claude-a","title":"claude","program":"claude","folder":"/work/shop","state":"needs_you","stateAt":1766671200000,"lines":["one","two"],"cols":120,"rows":40,"tmux":{"session":"claude-a","window":"main","index":0},"lastSeq":8,"phones":[],"more":1}"""

    @Test fun theListWithItsSigns() = runBlocking {
        WireFixture { Reply.Json(200, """{"data":{"tmux":"ready","terminals":[$tile,{"key":"x","title":"t","program":"p","folder":"/","state":"asleep","stateAt":1,"lines":[],"cols":80,"rows":24,"phones":["Pixel"]}]}}""") }.use { fixture ->
            val list = client.list(fixture.server)
            assertEquals("ready", list.tmux)
            assertEquals(listOf(Terminal.State.NeedsYou, null), list.terminals.map { it.state })
            assertEquals(listOf("one", "two"), list.terminals[0].lines)
            assertEquals("GET /api/experimental/terminals", fixture.requests.single().route)
        }
    }

    @Test fun theStreamIsReadToTheByte() = runBlocking {
        val torn = byteArrayOf(0xF0.toByte(), 0x9F.toByte())
        val data = Base64.getEncoder().encodeToString(torn)
        val body = "event: pane\ndata: {\"type\":\"pane\",\"terminal\":$tile}\n\n" +
            "event: reset\ndata: {\"type\":\"reset\",\"seq\":6,\"cols\":120,\"rows\":40,\"checkpoint\":\"$data\"}\n\n: heartbeat\n\n" +
            "event: output\ndata: {\"type\":\"output\",\"seq\":8,\"data\":\"$data\"}\n\n" +
            "event: news\ndata: {\"type\":\"news\"}\n\n"
        WireFixture { Reply.Json(200, body) }.use { fixture ->
            var end: Throwable? = null
            val events = client.stream(fixture.server, "pty_1", "me", 4).catch { end = it }.toList()
            assertEquals("claude-a", (events[0] as TerminalEvent.Opened).terminal.name)
            assertEquals(TerminalSize(120, 40), (events[1] as TerminalEvent.Screen).size)
            val output = events[2] as TerminalEvent.Output
            assertEquals(8L, output.place)
            assertArrayEquals(torn, output.data)
            assertEquals(3, events.size)
            // A stream that simply stops is a broken line, tried again.
            assertEquals(true, (end as OpenCodeClientError).transport != null)
            val request = fixture.requests.single()
            assertEquals("GET /api/experimental/terminals/pty_1/stream", request.route)
            assertEquals("me" to "4", request.queryValue("viewer") to request.queryValue("after"))
        }
    }

    @Test fun aRefusedStreamSaysWhy() = runBlocking {
        WireFixture { Reply.Json(403, """{"_tag":"TerminalsOffError","kind":"terminals_off","message":"off"}""") }.use { fixture ->
            var end: Throwable? = null
            client.stream(fixture.server, "pty_1", "me", null).catch { end = it }.toList()
            assertEquals("terminals_off", (end as OpenCodeClientError).refusal)
            assertNull(fixture.requests.single().queryValue("after"))
        }
    }

    @Test fun typingCarriesItsNumberAndSize() = runBlocking {
        WireFixture { Reply.status(204) }.use { fixture ->
            client.type(fixture.server, "pty_1", "me", 7, "é".encodeToByteArray(), TerminalSize(50, 20))
            val request = fixture.requests.single()
            assertEquals("POST /api/experimental/terminals/pty_1/input", request.route)
            assertEquals("w6k=", request.json()["data"]!!.jsonPrimitive.content)
            assertEquals("7", request.json()["n"]!!.jsonPrimitive.content)
            assertEquals("50", request.json()["cols"]!!.jsonPrimitive.content)
        }
    }

    @Test fun aShellIsNeverStartedTwice() = runBlocking {
        for ((opening, times) in listOf(TerminalOpening() to 1, TerminalOpening(name = "claude-a") to 2)) {
            WireFixture { Reply.status(502) }.use { fixture ->
                val quick = RetryPolicy.request.copy(baseDelay = 1.milliseconds, maxDelay = 1.milliseconds)
                withContext(NetworkRetry.policy.asContextElement(quick) + NetworkRetry.clock.asContextElement(Clock.liveValue)) {
                    try { client.open(fixture.server, opening) } catch (_: OpenCodeClientError) { }
                }
                assertEquals(times > 1, fixture.requests.size > 1)
            }
        }
    }
}
