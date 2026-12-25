package ai.opencode.phone

import java.io.File
import java.security.MessageDigest
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Ignore
import org.junit.Test

class PhoneLibraryTests {
    private lateinit var folder: File

    @Before
    fun setUp() {
        folder = File(System.getProperty("java.io.tmpdir"), "phonelibrary-tests-" + UUID.randomUUID())
        folder.mkdirs()
    }

    @After
    fun tearDown() {
        folder.deleteRecursively()
    }

    // MARK: - Helpers

    private fun makeCard(payload: ByteArray, name: String = "Test model"): PhoneModelCard {
        val hash = MessageDigest.getInstance("SHA-256").digest(payload)
            .joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }
        return PhoneModelCard(
            name = name,
            maker = "Test maker",
            country = "Test country",
            licence = "MIT",
            repo = "test/model-GGUF",
            commit = "a".repeat(40),
            file = "model.gguf",
            bytes = payload.size.toLong(),
            sha256 = hash,
            usesTools = false,
        )
    }

    private fun makeLibrary(fake: FakeSession, pieceBytes: Long = 16, who: String? = null): PhoneLibrary =
        PhoneLibrary(folder, fake, pieceBytes = pieceBytes, who = who ?: PhoneLibrary.DEFAULT_WHO)

    private suspend fun waitUntil(timeoutMillis: Long = 5_000, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMillis
        while (System.currentTimeMillis() < deadline) {
            if (condition()) return
            delay(2)
        }
        fail("The test waited too long for something that did not happen.")
        throw IllegalStateException("unreachable")
    }

    private fun pieceNamesOnDisk(card: PhoneModelCard): Set<String> {
        val part = File(folder, card.sha256 + ".part")
        return part.list()?.filter { name -> name.isNotEmpty() && name.all { it.isDigit() } }?.toSet() ?: emptySet()
    }

    private fun savedFile(card: PhoneModelCard): ByteArray =
        File(File(folder, card.sha256), "model.gguf").readBytes()

    /** Two of our apps share the folder: what the other one finished is ready here too. */
    @Test
    fun testAModelTheOtherAppFinishedIsReadyAfterWeRemovedIt() = runBlocking {
        val payload = ByteArray(40) { it.toByte() }
        val card = makeCard(payload)
        val library = makeLibrary(FakeSession().apply { this.payload = payload })
        library.load(card)
        library.delete(card)
        assertEquals(PhoneModelState.None, library.state(card))
        makeLibrary(FakeSession().apply { this.payload = payload }, who = "other").load(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
        assertEquals(listOf(card), library.ready())
    }

    // MARK: - The whole job

    @Test
    fun testWholeLoad() = runBlocking {
        val payload = ByteArray(100) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply { this.payload = payload }
        val library = makeLibrary(fake)

        assertNull(library.path(card))

        library.load(card)

        assertEquals(PhoneModelState.Ready, library.state(card))
        val expected = File(File(folder, card.sha256), "model.gguf")
        assertEquals(expected, library.path(card))
        assertArrayEquals(payload, savedFile(card))
        val aboutText = File(File(folder, card.sha256), "about.json").readText()
        assertTrue(aboutText, aboutText.contains("\"name\":\"Test model\""))
        assertTrue(aboutText, aboutText.contains("\"maker\":\"Test maker\""))
        assertTrue(aboutText, aboutText.contains("\"licence\":\"MIT\""))
        assertTrue(aboutText, aboutText.contains("\"usesTools\":false"))
        assertTrue(aboutText, aboutText.contains("\"sha256\":\"" + card.sha256 + "\""))
        assertEquals(card, Json.decodeFromString(PhoneModelCard.serializer(), aboutText))
        val used = library.usedBytes()
        assertTrue(used > payload.size.toLong())
        assertFalse(File(folder, card.sha256 + ".part").exists())

        // A new start of the app knows it too, though it is none of the picked ones.
        val ready = makeLibrary(fake).ready()
        assertEquals(listOf(card), ready)
    }

    @Test
    fun testPauseAndResumeFetchesOnlyWhatIsMissing() = runBlocking {
        val payload = ByteArray(96) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply {
            this.payload = payload
            holdFromByte = 48
            startHolding()
        }
        val library = makeLibrary(fake)

        val load = launch(Dispatchers.Default) { library.load(card) }
        val part = File(folder, card.sha256 + ".part")
        waitUntil {
            // All six were asked for at once; three came.
            val names = part.list() ?: emptyArray()
            fake.heldCount == 3 && names.count { it.startsWith("0") } == 3
        }
        library.pause(card)
        load.join()

        val paused = library.state(card)
        if (paused !is PhoneModelState.Paused) {
            fail("Expected a pause, saw " + paused + ".")
            return@runBlocking
        }
        assertEquals(card.bytes, paused.of)
        assertEquals(48L, paused.done)
        val kept = pieceNamesOnDisk(card)
        assertEquals(setOf("00000", "00001", "00002"), kept)

        val before = fake.calls.size
        library.resume(card)
        assertEquals(PhoneModelState.Ready, library.state(card))

        val later = fake.calls.drop(before)
        assertEquals(3, later.size)
        for (call in later) {
            val range = FakeSession.parseRange(call.range)
            if (range == null) {
                fail("A file host call without a byte range.")
                return@runBlocking
            }
            val name = String.format("%05d", range.first / 16)
            assertFalse("Piece " + name + " was fetched again.", kept.contains(name))
        }
        assertArrayEquals(payload, savedFile(card))
    }

    @Test
    fun testRestartInTheMiddle() = runBlocking {
        val payload = ByteArray(96) { it.toByte() }
        val card = makeCard(payload)
        val part = File(folder, card.sha256 + ".part")
        part.mkdirs()
        for (index in 0 until 3) {
            val start = index * 16
            File(part, String.format("%05d", index)).writeBytes(payload.copyOfRange(start, start + 16))
        }
        // A note left by an app that died long ago. It must not stop this load.
        File(part, "loading.json").writeText("{\"who\":\"the-other-app\",\"since\":0}")

        val fake = FakeSession().apply { this.payload = payload }
        val library = makeLibrary(fake)
        library.load(card)

        assertEquals(PhoneModelState.Ready, library.state(card))
        assertEquals(3, fake.calls.size)
        for (call in fake.calls) {
            val range = FakeSession.parseRange(call.range) ?: continue
            assertTrue("A piece already on disk was fetched again.", range.first >= 48)
        }
        assertArrayEquals(payload, savedFile(card))
    }

    @Test
    fun testWrongHashThrowsThePiecesAway() = runBlocking {
        val payload = ByteArray(64) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply {
            this.payload = payload
            corruptFirstByte = true
        }
        val library = makeLibrary(fake)

        try {
            library.load(card)
            fail("The load should have failed.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.WrongFile, failure)
        }

        assertEquals(PhoneModelState.Failed(PhoneModelFailure.WrongFile), library.state(card))
        assertFalse(File(folder, card.sha256 + ".part").exists())
        assertNull(library.path(card))
    }

    @Test
    fun testNoSpace() = runBlocking {
        val payload = ByteArray(64) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply {
            this.payload = payload
            free = 1024
        }
        val library = makeLibrary(fake)
        val needed = card.bytes + 500L * 1024 * 1024

        try {
            library.load(card)
            fail("The load should have failed.")
        } catch (failure: PhoneModelFailure) {
            if (failure !is PhoneModelFailure.NoSpace) {
                fail("Expected a space failure, saw " + failure + ".")
                return@runBlocking
            }
            assertEquals(needed, failure.needed)
            assertEquals(1024L, failure.free)
        }

        assertEquals(PhoneModelState.Failed(PhoneModelFailure.NoSpace(needed = needed, free = 1024)), library.state(card))
    }

    @Test
    fun testGated() = runBlocking {
        val payload = ByteArray(32) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply {
            this.payload = payload
            gated = true
        }
        val library = makeLibrary(fake)

        try {
            library.load(card)
            fail("The load should have failed.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.Gated(repo = card.repo), failure)
        }
        assertEquals(PhoneModelState.Failed(PhoneModelFailure.Gated(repo = card.repo)), library.state(card))
    }

    @Test
    fun testSecretGoesOnlyToHuggingFace() = runBlocking {
        val payload = ByteArray(64) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply { this.payload = payload }
        val library = makeLibrary(fake)
        library.load(card, token = "hf_secret")

        val website = fake.calls.filter { it.url.host == "huggingface.co" }
        val fileHost = fake.calls.filter { it.url.host == "cdn.test" }
        assertFalse(website.isEmpty())
        assertFalse(fileHost.isEmpty())
        for (call in website) {
            assertEquals("Bearer hf_secret", call.authorization)
        }
        for (call in fileHost) {
            assertNull("The secret went to the file host.", call.authorization)
        }
    }

    @Test
    fun testDeleteFreesTheSpace() = runBlocking {
        val payload = ByteArray(64) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply { this.payload = payload }
        val library = makeLibrary(fake)
        library.load(card)

        val before = library.usedBytes()
        assertTrue(before > 0)
        library.delete(card)
        assertEquals(0L, library.usedBytes())
        assertEquals(PhoneModelState.None, library.state(card))
        assertNull(library.path(card))
    }

    @Test
    fun testTwoAppsDoNotLoadTheSameFileAtOnce() = runBlocking {
        val payload = ByteArray(64) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply {
            this.payload = payload
            holdFromByte = 0
            startHolding()
        }
        val first = makeLibrary(fake, who = "app-a")
        val second = makeLibrary(fake, who = "app-b")

        val load = launch(Dispatchers.Default) { first.load(card) }
        waitUntil { fake.heldCount > 0 }

        try {
            second.load(card)
            fail("The second app should have been refused.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.Other("Another app is getting this model."), failure)
        }
        assertEquals(PhoneModelState.None, second.state(card))

        fake.releaseAll()
        load.join()
        assertEquals(PhoneModelState.Ready, first.state(card))
    }

    /** An app that was ended in the middle leaves its own fresh note behind. It must not lock itself out. */
    @Test
    fun testOwnNoteDoesNotStopTheSameApp() = runBlocking {
        val payload = ByteArray(64) { it.toByte() }
        val card = makeCard(payload)
        val part = File(folder, card.sha256 + ".part")
        part.mkdirs()
        val note = "{\"who\":\"" + PhoneLibrary.DEFAULT_WHO + "\",\"since\":" + (System.currentTimeMillis() / 1000.0) + "}"
        File(part, "loading.json").writeText(note)
        val fake = FakeSession().apply { this.payload = payload }
        val library = makeLibrary(fake)
        library.load(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
    }

    /** Ended while the pieces were being joined: two and a half pieces stand in the file, the rest beside it. */
    @Test
    fun testEndedWhileJoiningFetchesNothingAgain() = runBlocking {
        val payload = ByteArray(90) { it.toByte() }
        val card = makeCard(payload)
        val part = File(folder, card.sha256 + ".part")
        part.mkdirs()
        File(part, "model.gguf").writeBytes(payload.copyOfRange(0, 40))
        for (index in 2 until 6) {
            File(part, String.format("%05d", index)).writeBytes(
                payload.copyOfRange(index * 16, minOf(90, index * 16 + 16)),
            )
        }
        val fake = FakeSession().apply { this.payload = payload }
        val library = makeLibrary(fake)
        assertEquals(PhoneModelState.Paused(done = 90, of = 90), library.state(card))
        library.load(card)
        assertTrue(fake.calls.isEmpty())
        assertArrayEquals(payload, savedFile(card))
    }

    @Test
    fun testWhatIsAlreadyHereNeedsNoRoomAgain() = runBlocking {
        val payload = ByteArray(64) { it.toByte() }
        val card = makeCard(payload)
        val part = File(folder, card.sha256 + ".part")
        part.mkdirs()
        File(part, "00000").writeBytes(payload.copyOfRange(0, 16))
        val fake = FakeSession().apply {
            this.payload = payload
            free = PhoneLibrary.spareBytes + 48
        }
        val library = makeLibrary(fake)
        library.load(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
    }

    /** The real website and the real downloader, one small piece of the smallest model. Only where asked for. */
    @Ignore("no network asked for")
    @Test
    fun testRealWebsiteGivesTheAskedPiece() = runBlocking {
        val card = pickedPhoneModelCards.last()
        val part = File(folder, card.sha256 + ".part")
        part.mkdirs()
        val device = object : PhoneDevice {
            override fun freeBytes(folder: File): Long = folder.usableSpace
            override fun isOffline(): Boolean = false
            override fun isMetered(): Boolean = false
            override fun totalMemoryBytes(): Long = 0
        }
        val session = PhoneLibraryLiveSession(folder, PhoneLibraryLiveSession.defaultClient(), device)
        try {
            val url = "https://huggingface.co/" + card.repo + "/resolve/" + card.commit + "/" + card.file
            val destination = File(part, "00000")
            val result = session.perform(
                PhoneDownloadGuard.request(url.toHttpUrl(), "bytes=0-1048575", null),
                destination,
                allowsCellular = true,
            )
            assertEquals(206, result.status)
            val data = destination.readBytes()
            assertEquals(1_048_576, data.size)
            assertEquals("GGUF", data.copyOfRange(0, 4).decodeToString())
            val hits = PhoneModelSearch(session).search("qwen & friends")
            assertTrue(hits.isNotEmpty())
        } finally {
            session.close()
        }
    }

    // MARK: - The verdict

    @Test
    fun testVerdictAtFourSixEightTwelveGigabytes() {
        val memories = listOf(4L, 6L, 8L, 12L).map { it * 1024 * 1024 * 1024 }
        val expected = mapOf(
            "Qwen3.5 4B" to listOf(PhoneModelVerdict.No, PhoneModelVerdict.No, PhoneModelVerdict.Slowly, PhoneModelVerdict.Well),
            "Ministral 3 3B" to listOf(PhoneModelVerdict.No, PhoneModelVerdict.Slowly, PhoneModelVerdict.Well, PhoneModelVerdict.Well),
            "Gemma 4 E2B" to listOf(PhoneModelVerdict.No, PhoneModelVerdict.No, PhoneModelVerdict.Slowly, PhoneModelVerdict.Well),
            "Granite 4.2 3B" to listOf(PhoneModelVerdict.No, PhoneModelVerdict.Slowly, PhoneModelVerdict.Well, PhoneModelVerdict.Well),
            "SmolLM3 3B" to listOf(PhoneModelVerdict.No, PhoneModelVerdict.Slowly, PhoneModelVerdict.Well, PhoneModelVerdict.Well),
            "Phi-4 mini" to listOf(PhoneModelVerdict.No, PhoneModelVerdict.Slowly, PhoneModelVerdict.Well, PhoneModelVerdict.Well),
            "Qwen3.5 2B" to listOf(PhoneModelVerdict.Slowly, PhoneModelVerdict.Well, PhoneModelVerdict.Well, PhoneModelVerdict.Well),
            "Qwen3.5 0.8B" to listOf(PhoneModelVerdict.Well, PhoneModelVerdict.Well, PhoneModelVerdict.Well, PhoneModelVerdict.Well),
        )
        val needs = mapOf(
            "Qwen3.5 4B" to 3_886_081_771L,
            "Ministral 3 3B" to 3_203_079_659L,
            "Gemma 4 E2B" to 4_306_752_212L,
            "Granite 4.2 3B" to 3_314_616_484L,
            "SmolLM3 3B" to 2_936_604_308L,
            "Phi-4 mini" to 3_599_658_612L,
            "Qwen3.5 2B" to 2_206_964_416L,
            "Qwen3.5 0.8B" to 1_346_397_888L,
        )

        assertEquals(8, pickedPhoneModelCards.size)
        assertEquals(
            listOf("Qwen3.5 4B", "Ministral 3 3B", "Gemma 4 E2B", "Granite 4.2 3B", "SmolLM3 3B", "Phi-4 mini", "Qwen3.5 2B", "Qwen3.5 0.8B"),
            pickedPhoneModelCards.map { it.name },
        )
        for (card in pickedPhoneModelCards) {
            val wanted = expected[card.name] ?: run {
                fail("No expected verdict for " + card.name + ".")
                return
            }
            for ((index, memory) in memories.withIndex()) {
                assertEquals(
                    card.name + " at " + memory + " bytes of memory.",
                    wanted[index],
                    card.verdict(phoneMemory = memory),
                )
            }
            assertEquals(card.name + " needs.", needs[card.name] ?: -1L, PhoneModelFit.needs(card.bytes))
        }
    }

    // MARK: - Refusals

    @Test
    fun testOffline() = runBlocking {
        val payload = ByteArray(32) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply {
            this.payload = payload
            offline = true
        }
        val library = makeLibrary(fake)

        try {
            library.load(card)
            fail("The load should have failed.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.Offline, failure)
        }
        assertEquals(PhoneModelState.Failed(PhoneModelFailure.Offline), library.state(card))
    }

    @Test
    fun testNeedsWiFi() = runBlocking {
        val payload = ByteArray(32) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply {
            this.payload = payload
            cellular = true
        }
        val library = makeLibrary(fake)

        try {
            library.load(card)
            fail("The load should have failed.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.NeedsWiFi, failure)
        }
        assertEquals(PhoneModelState.Failed(PhoneModelFailure.NeedsWiFi), library.state(card))
    }

    @Test
    fun testCellularAllowedWhenAsked() = runBlocking {
        val payload = ByteArray(32) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply {
            this.payload = payload
            cellular = true
        }
        val library = makeLibrary(fake)
        library.load(card, allowsCellular = true)
        assertEquals(PhoneModelState.Ready, library.state(card))
    }

    // MARK: - Watching

    @Test
    fun testStatesStreamShowsProgress() = runBlocking {
        val payload = ByteArray(32) { it.toByte() }
        val card = makeCard(payload)
        val fake = FakeSession().apply { this.payload = payload }
        val library = makeLibrary(fake)
        val updates = Channel<List<PhoneModelUpdate>>(Channel.UNLIMITED)
        val collector = launch(Dispatchers.Default) {
            library.states().collect { updates.send(it) }
        }
        val first = updates.receive()
        assertEquals(pickedPhoneModelCards.size, first.size)
        assertTrue(first.all { it.state == PhoneModelState.None })

        library.load(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
        var sawReady = false
        withTimeout(5_000) {
            while (true) {
                val next = updates.receive()
                if (next.any { it.card == card && it.state == PhoneModelState.Ready }) {
                    sawReady = true
                    break
                }
            }
        }
        assertTrue(sawReady)
        collector.cancel()
    }

    // MARK: - Search

    @Test
    fun testSearchHidesBannedMakers() = runBlocking {
        val json = """
            [{"id":"unsloth/Qwen3.5-4B-GGUF","downloads":10,"gated":false},
             {"id":"meta/Llama-3.2-1B-GGUF","downloads":9,"gated":"manual"},
             {"id":"ai-forever/foo-GGUF","downloads":5,"gated":false},
             {"id":"sberbank-ai/bar-GGUF","downloads":3},
             {"id":"someone/gigachat-thing-GGUF","downloads":2},
             {"id":"acme/kandinsky-art-GGUF","downloads":1}]
        """.trimIndent()
        val fake = FakeSession().apply { apiBody = json.toByteArray() }
        val search = PhoneModelSearch(fake)
        val hits = search.search("qwen")
        assertEquals(listOf("unsloth/Qwen3.5-4B-GGUF", "meta/Llama-3.2-1B-GGUF"), hits.map { it.repo })
        assertEquals(10, hits.first().downloads)
        assertFalse(hits.first().isGated)
        assertTrue(hits.last().isGated)
    }

    @Test
    fun testFilesDropSplitPicturesAndBigFiles() = runBlocking {
        val json = """
            [{"type":"file","path":"model-Q4_K_M.gguf","size":100,"lfs":{"oid":"AA11","size":100}},
             {"type":"file","path":"model-Q4_K_M-00001-of-00002.gguf","size":50,"lfs":{"oid":"BB22","size":50}},
             {"type":"file","path":"mmproj-model.gguf","size":10,"lfs":{"oid":"CC33","size":10}},
             {"type":"file","path":"huge.gguf","size":9000000000,"lfs":{"oid":"DD44","size":9000000000}},
             {"type":"file","path":"README.md","size":1},
             {"type":"file","path":"nohash.gguf","size":5}]
        """.trimIndent()
        val fake = FakeSession().apply { apiBody = json.toByteArray() }
        val search = PhoneModelSearch(fake)
        val files = search.files(repo = "acme/model-GGUF", commit = "abc123")
        assertEquals(listOf("model-Q4_K_M.gguf"), files.map { it.file })
        assertEquals(100L, files.first().bytes)
        assertEquals("aa11", files.first().sha256)

        val file = files.first()
        val card = search.card(
            repo = "acme/model-GGUF",
            commit = "abc123",
            file = file,
            name = "Found model",
            maker = "Acme",
            country = "United States",
            licence = "Apache-2.0",
        )
        assertEquals("aa11", card.sha256)
        assertEquals("abc123", card.commit)
        assertFalse(card.usesTools)
    }
}
