package ai.opencode.server

import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.platform.app.InstrumentationRegistry
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Against a real relay with a real computer behind it: `-e relayHost <name>`. The live pools, as the app uses them. */
class RelayGreetingTest {
    private val host = InstrumentationRegistry.getArguments().getString("relayHost").orEmpty().also { assumeTrue(it.isNotEmpty()) }
    private val pools = OpenCodeTransport.pools(TransportSecurity.interceptor)
    private fun ask(path: String) = Request.Builder().url("https://$host$path").header("Authorization", "Bearer lab")

    @Test fun aPageAndAReusedConnection() = repeat(5) {
        pools.request.newCall(ask("/hello").build()).execute().use {
            assertEquals("hello from the computer", it.body.string())
            assertEquals(Protocol.HTTP_1_1, it.protocol)
        }
    }

    @Test fun aRedirect() = pools.request.newCall(ask("/away").build()).execute().use { assertEquals("hello from the computer", it.body.string()) }

    @Test fun anUploadArrivesWhole() {
        val bytes = ByteArray(5 shl 20) { (it * 31).toByte() }
        val sum = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        pools.request.newCall(ask("/upload").post(bytes.toRequestBody()).build()).execute().use {
            val answer = it.body.string()
            assertTrue(answer, sum in answer && "Bearer lab" in answer)
        }
    }

    @Test fun aBigFile() = pools.media.newCall(ask("/big").build()).execute().use { assertEquals(20 shl 20, it.body.bytes().size) }

    @Test fun eventsArriveOneByOne() = pools.eventStream.newCall(ask("/events").build()).execute().use {
        val times = mutableListOf<Long>()
        while (true) { val line = it.body.source().readUtf8Line() ?: break; if (line.startsWith("data:")) times += System.nanoTime() }
        assertEquals(5, times.size)
        assertTrue("they came in one lump", (times.last() - times.first()) / 1_000_000 > 1000)
    }

    @Test fun aWebSocket() {
        val heard = LinkedBlockingQueue<String>()
        val socket = pools.longPoll.newWebSocket(ask("/ws").build(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) { heard += text }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { heard += "failed: $t" }
        })
        socket.send("are you there")
        assertEquals("are you there", heard.poll(20, TimeUnit.SECONDS))
        socket.close(1000, null)
    }

    @Test fun manyAtOnce() {
        val good = java.util.concurrent.atomic.AtomicInteger()
        (1..12).map { thread { pools.request.newCall(ask("/hello").build()).execute().use { if (it.isSuccessful) good.incrementAndGet() } } }.forEach { it.join() }
        assertEquals(12, good.get())
    }

    @Test fun otherServersAreGreetedAsBefore() = pools.request.newCall(Request.Builder().url("https://api.rhobear.ai/v1/health").build()).execute().use {
        assertEquals(200, it.code)
        assertEquals(Protocol.HTTP_2, it.protocol)
    }

    @Test fun withoutTheGreetingNothingAnswers() {
        try {
            OkHttpClient().newCall(ask("/hello").build()).execute().use { fail("an ordinary program got ${it.code}") }
        } catch (_: IOException) {
        }
    }

    @Test fun thePhonesOwnBrowserGetsNothing() {
        val done = CountDownLatch(1)
        var error: String? = null
        var title: String? = null
        val run = InstrumentationRegistry.getInstrumentation()
        run.runOnMainSync {
            WebView(run.targetContext).apply {
                webViewClient = object : WebViewClient() {
                    override fun onReceivedError(view: WebView, request: WebResourceRequest, e: WebResourceError) { error = e.description.toString() }
                    override fun onPageFinished(view: WebView, url: String) = view.evaluateJavascript("document.body.innerText") { title = it; done.countDown() }
                }
                loadUrl("https://$host/hello")
            }
        }
        assertTrue(done.await(40, TimeUnit.SECONDS))
        assertTrue("no error, it shows $title", error != null)
        assertTrue("$title", "hello from the computer" !in title.orEmpty())
        android.util.Log.i("RelayGreeting", "WebView says: $error")
    }
}
