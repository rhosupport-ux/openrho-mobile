package ai.opencode.phone

import java.io.File
import java.net.InetAddress
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/** The live session against a local server: the wire behaviour the fake cannot show. */
class PhoneLibraryLiveTests {
    private lateinit var folder: File
    private val servers = mutableListOf<MockWebServer>()

    private val device = object : PhoneDevice {
        override fun freeBytes(folder: File): Long = folder.usableSpace
        override fun isOffline(): Boolean = false
        override fun isMetered(): Boolean = false
        override fun totalMemoryBytes(): Long = 0
    }

    @Before
    fun setUp() {
        folder = File(System.getProperty("java.io.tmpdir"), "phonelibrary-live-" + UUID.randomUUID())
        folder.mkdirs()
    }

    @After
    fun tearDown() {
        for (server in servers) server.close()
        folder.deleteRecursively()
    }

    private fun server(): MockWebServer = MockWebServer().also {
        it.start()
        servers.add(it)
    }

    private fun session(client: OkHttpClient = PhoneLibraryLiveSession.defaultClient()): PhoneLibraryLiveSession =
        PhoneLibraryLiveSession(folder, client, device)

    @Test
    fun testRangeAnswerOf200IsRefused() = runBlocking {
        val server = server()
        server.enqueue(MockResponse.Builder().code(200).body("the whole file").build())
        val destination = File(folder, "piece")
        val live = session()
        try {
            live.perform(
                PhoneDownloadGuard.request(server.url("/model.gguf").toString().toHttpUrl(), "bytes=0-3", null),
                destination,
                allowsCellular = true,
            )
            fail("A 200 answer to a range ask should have been refused.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.Other("The download did not resume."), failure)
        }
        assertFalse(destination.exists())
        live.close()
    }

    @Test
    fun testRangeAnswerWithAnotherLengthIsRefused() = runBlocking {
        val server = server()
        server.enqueue(MockResponse.Builder().code(206).body("abcdef").build())
        val destination = File(folder, "piece")
        val live = session()
        try {
            live.perform(
                PhoneDownloadGuard.request(server.url("/model.gguf").toString().toHttpUrl(), "bytes=16-19", null),
                destination,
                allowsCellular = true,
            )
            fail("A 206 answer of the wrong length should have been refused.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.Other("A piece of the file came back the wrong size."), failure)
        }
        assertFalse(destination.exists())
        live.close()
    }

    @Test
    fun testRangePieceIsWritten() = runBlocking {
        val server = server()
        server.enqueue(MockResponse.Builder().code(206).body("abcd").build())
        val destination = File(folder, "piece")
        val live = session()
        val result = live.perform(
            PhoneDownloadGuard.request(server.url("/model.gguf").toString().toHttpUrl(), "bytes=16-19", null),
            destination,
            allowsCellular = true,
        )
        assertEquals(206, result.status)
        assertEquals("abcd", destination.readText())
        live.close()
    }

    /**
     * The secret goes to the request for huggingface.co and not to the file host it points at. Both names
     * resolve to the local servers here, so the request really travels.
     */
    @Test
    fun testSecretGoesOnlyToHuggingFaceAcrossARedirect() = runBlocking {
        val first = server()
        val second = server()
        first.enqueue(
            MockResponse.Builder()
                .code(302)
                .addHeader("Location", "http://cdn.test:" + second.port + "/model.gguf?signed=1")
                .build(),
        )
        second.enqueue(MockResponse.Builder().code(206).body("GGUF").build())
        val dns = object : Dns {
            override fun lookup(hostname: String): List<InetAddress> = listOf(InetAddress.getByName("127.0.0.1"))
        }
        val client = OkHttpClient.Builder()
            .dns(dns)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
        val live = session(client)
        val destination = File(folder, "piece")
        val url = ("http://huggingface.co:" + first.port + "/unsloth/Qwen3.5-4B-GGUF/resolve/abc/model.gguf").toHttpUrl()
        val result = live.perform(PhoneDownloadGuard.request(url, null, "hf_secret"), destination, allowsCellular = true)

        assertEquals(206, result.status)
        assertEquals("cdn.test", result.url.host)
        assertEquals("GGUF", destination.readText())
        val asked = first.takeRequest()
        assertEquals("huggingface.co", asked.url.host)
        assertEquals("Bearer hf_secret", asked.headers["Authorization"])
        val forwarded = second.takeRequest()
        assertEquals("cdn.test", forwarded.url.host)
        assertNull("The secret went to the file host.", forwarded.headers["Authorization"])
        live.close()
    }

    /** A pause stops the pieces writing into the part folder and into every folder below it, and nothing beside it. */
    @Test
    fun testCancelStopsPiecesInSubFoldersOnly() = runBlocking {
        val server = server()
        server.enqueue(MockResponse.Builder().code(206).body("abcd").bodyDelay(3, TimeUnit.SECONDS).build())
        server.enqueue(MockResponse.Builder().code(206).body("wxyz").bodyDelay(3, TimeUnit.SECONDS).build())
        val part = File(folder, "abc.part").apply { mkdirs() }
        val sibling = File(folder, "abc.part-other").apply { mkdirs() }
        val live = session()
        val first = async(Dispatchers.IO) {
            runCatching {
                live.perform(
                    PhoneDownloadGuard.request(
                        server.url("/repo/resolve/abc/speech.gguf").toString().toHttpUrl(),
                        "bytes=0-3",
                        null,
                    ),
                    File(part, ".f00000/00000"),
                    allowsCellular = true,
                )
            }
        }
        val second = async(Dispatchers.IO) {
            runCatching {
                live.perform(
                    PhoneDownloadGuard.request(
                        server.url("/repo/resolve/abc/speech.gguf").toString().toHttpUrl(),
                        "bytes=0-3",
                        null,
                    ),
                    File(sibling, ".f00000/00000"),
                    allowsCellular = true,
                )
            }
        }
        server.takeRequest()
        server.takeRequest()
        live.cancelDownloads(part)
        assertTrue("The piece below the folder was not stopped.", first.await().isFailure)
        assertTrue("A folder that only begins with the same letters was stopped.", second.await().isSuccess)
        live.close()
    }

    @Test
    fun testMeteredDeviceNeedsTheYes() = runBlocking {
        val server = server()
        val metered = object : PhoneDevice {
            override fun freeBytes(folder: File): Long = 0
            override fun isOffline(): Boolean = false
            override fun isMetered(): Boolean = true
            override fun totalMemoryBytes(): Long = 0
        }
        val live = PhoneLibraryLiveSession(folder, PhoneLibraryLiveSession.defaultClient(), metered)
        val url = server.url("/model.gguf").toString().toHttpUrl()
        try {
            live.perform(PhoneDownloadGuard.request(url, null, null), File(folder, "piece"), allowsCellular = false)
            fail("A metered phone without the yes should have been refused.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.NeedsWiFi, failure)
        }
        server.enqueue(MockResponse.Builder().code(200).body("{}").build())
        val result = live.perform(PhoneDownloadGuard.request(url, null, null), null, allowsCellular = true)
        assertEquals(200, result.status)
        live.close()
    }
}
