package ai.opencode.phone

import java.io.File
import java.security.MessageDigest
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * A voice model is not one file: the hearing model is four, the speaking model seven, and every voice brings one
 * small sound of its own. These tests fetch such a model as one card.
 */
class PhoneModelFilesTests {
    private lateinit var folder: File

    @Before
    fun setUp() {
        folder = File(System.getProperty("java.io.tmpdir"), "phonelibrary-files-" + UUID.randomUUID())
        folder.mkdirs()
    }

    @After
    fun tearDown() {
        folder.deleteRecursively()
    }

    // MARK: - Helpers

    private data class Part(
        val path: String,
        val payload: ByteArray,
        val repo: String? = null,
        val commit: String? = null,
        val from: String? = null,
    )

    /** A file of 32 bytes, cut from a run of bytes that differs per file. */
    private fun part(path: String, start: Int, repo: String? = null, commit: String? = null): Part =
        Part(path, ByteArray(32) { (start + it).toByte() }, repo, commit)

    private fun threeParts(): List<Part> = listOf(
        part("speech.gguf", 0),
        part("voices/en.onnx", 32),
        part("hearing/model.bin", 64),
    )

    private fun file(part: Part): PhoneModelFile = PhoneModelFile(
        path = part.path,
        bytes = part.payload.size.toLong(),
        sha256 = hash(part.payload),
        repo = part.repo,
        commit = part.commit,
        from = part.from,
    )

    private fun makeCard(parts: List<Part>, name: String = "Voice model"): PhoneModelCard {
        val files = parts.map(::file)
        return PhoneModelCard(
            name = name,
            maker = "Test maker",
            country = "Test country",
            licence = "MIT",
            repo = "test/voice-kit",
            commit = commit,
            file = "",
            bytes = files.sumOf { it.bytes },
            sha256 = PhoneModelCard.sha256(files),
            usesTools = false,
            files = files,
        )
    }

    private fun fake(parts: List<Part>): FakeSession = FakeSession().apply {
        payloads = parts.associate { it.path to it.payload }
    }

    private fun makeLibrary(fake: FakeSession): PhoneLibrary =
        PhoneLibrary(folder, fake, pieceBytes = 16, who = "test-app")

    private fun partFolder(card: PhoneModelCard): File = File(folder, card.sha256 + ".part")

    private fun readyFolder(card: PhoneModelCard): File = File(folder, card.sha256)

    /** Pieces of one file of the set that are on disk, by name. */
    private fun pieceNames(card: PhoneModelCard, file: Int): Set<String> {
        val sub = File(partFolder(card), String.format(".f%05d", file))
        val names = sub.list() ?: emptyArray()
        return names.filter { it.isNotEmpty() && it.all { character -> character.isDigit() } }.toSet()
    }

    private suspend fun waitUntil(timeoutMillis: Long = 10_000, condition: suspend () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMillis
        while (System.currentTimeMillis() < deadline) {
            if (condition()) return
            delay(2)
        }
        fail("The test waited too long for something that did not happen.")
        throw IllegalStateException("unreachable")
    }

    // MARK: - The whole job

    @Test
    fun testThreeFilesArriveWhole() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts)
        val library = makeLibrary(fake)

        assertNull(library.path(card))
        assertNull(library.folder(card))

        library.load(card)

        assertEquals(PhoneModelState.Ready, library.state(card))
        val ready = library.folder(card)
        assertNotNull(ready)
        val modelFolder = ready!!
        assertEquals(readyFolder(card), modelFolder)
        for (part in parts) {
            assertArrayEquals(part.payload, File(modelFolder, part.path).readBytes())
        }
        assertNull(library.path(card))
        assertFalse(partFolder(card).exists())

        val about = Json.decodeFromString(PhoneModelCard.serializer(), File(modelFolder, "about.json").readText())
        assertEquals(card, about)
        assertEquals(
            setOf("about.json", "speech.gguf", "voices", "hearing"),
            modelFolder.list()!!.toSet(),
        )

        // A new start of the app sees the same thing from disk.
        val fresh = PhoneLibrary(folder, fake, pieceBytes = 16)
        assertEquals(PhoneModelState.Ready, fresh.state(card))
        assertEquals(readyFolder(card), fresh.folder(card))
        // The card comes back from its about.json alone, so a model the page did not know about is listed too.
        assertEquals(listOf(card), fresh.ready())
        // A voice of several files answers no chat, so no chat offers it.
        assertEquals(emptyList<PhoneModelCard>(), fresh.chatModels())
        fresh.close()
        library.close()
    }

    /**
     * The progress of the whole card is one sum, and three pieces are on their way at a time, whichever files they
     * belong to: a stop throws an unfinished piece away, so only a few are ever open.
     */
    @Test
    fun testProgressIsOneSumAndThreePiecesGoAtOnce() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts).apply {
            holdPaths = setOf("voices/en.onnx", "hearing/model.bin")
            startHolding()
        }
        val library = makeLibrary(fake)

        val load = async(Dispatchers.Default) { library.load(card) }
        waitUntil { fake.heldCount == 3 }
        waitUntil { library.state(card) == PhoneModelState.Loading(done = 32, of = 96) }
        // The last piece waits for one of the three to end.
        assertEquals(3, fake.heldCount)

        fake.releaseAll()
        load.await()
        assertEquals(PhoneModelState.Ready, library.state(card))
        library.close()
    }

    @Test
    fun testPauseAndResumeFetchesOnlyWhatIsMissing() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts).apply {
            holdPaths = setOf("voices/en.onnx")
            startHolding()
        }
        val library = makeLibrary(fake)

        val first = File(partFolder(card), ".f00000")
        val third = File(partFolder(card), ".f00002")
        val load = async(Dispatchers.Default) { library.load(card) }
        waitUntil {
            val firstNames = first.list() ?: emptyArray()
            val thirdNames = third.list() ?: emptyArray()
            fake.heldCount == 2 &&
                firstNames.count { it.isNotEmpty() && it.all { character -> character.isDigit() } } == 2 &&
                thirdNames.count { it.isNotEmpty() && it.all { character -> character.isDigit() } } == 2
        }
        library.pause(card)
        load.join()

        assertEquals(PhoneModelState.Paused(done = 64, of = 96), library.state(card))
        assertEquals(setOf("00000", "00001"), pieceNames(card, 0))
        assertEquals(setOf("00000", "00001"), pieceNames(card, 2))

        val before = fake.calls.size
        library.resume(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
        val later = fake.calls.drop(before)
        assertEquals(2, later.size)
        assertEquals(setOf("voices/en.onnx"), later.mapNotNull { FakeSession.filePath(it.url) }.toSet())
        assertArrayEquals(parts[1].payload, File(readyFolder(card), "voices/en.onnx").readBytes())
        library.close()
    }

    /**
     * The app was ended between two files: the first is joined and marked, the second has one piece, the third has
     * nothing.
     */
    @Test
    fun testAppEndedBetweenFilesKeepsTheCheckedOne() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val part = partFolder(card)
        val first = File(part, ".f00000").apply { mkdirs() }
        File(first, "model.gguf").writeBytes(parts[0].payload)
        File(first, "checked").writeBytes(ByteArray(0))
        val second = File(part, ".f00001").apply { mkdirs() }
        File(second, "00000").writeBytes(parts[1].payload.copyOfRange(0, 16))

        val fake = fake(parts)
        val library = makeLibrary(fake)
        assertEquals(PhoneModelState.Paused(done = 48, of = 96), library.state(card))

        library.load(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
        assertEquals(
            setOf("voices/en.onnx", "hearing/model.bin"),
            fake.calls.mapNotNull { FakeSession.filePath(it.url) }.toSet(),
        )
        val secondRanges = fake.calls
            .filter { FakeSession.filePath(it.url) == "voices/en.onnx" }
            .mapNotNull { FakeSession.parseRange(it.range) }
        assertEquals(listOf(16), secondRanges.map { it.first })

        val ready = readyFolder(card)
        assertArrayEquals(parts[0].payload, File(ready, "speech.gguf").readBytes())
        assertFalse(File(ready, ".f00000").exists())
        assertFalse(File(ready, "checked").exists())
        library.close()
    }

    @Test
    fun testOneWrongHashThrowsOnlyThatFileAway() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts).apply { corruptPath = "voices/en.onnx" }
        val library = makeLibrary(fake)

        try {
            library.load(card)
            fail("The load should have failed.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.WrongFile, failure)
        }
        val part = partFolder(card)
        assertFalse(File(part, ".f00001").exists())
        assertTrue(File(part, ".f00000/checked").isFile)
        assertTrue(File(part, ".f00002/00001").isFile)
        assertEquals(PhoneModelState.Failed(PhoneModelFailure.WrongFile), library.state(card))

        fake.corruptPath = null
        val before = fake.calls.size
        library.load(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
        val later = fake.calls.drop(before)
        assertEquals(2, later.size)
        assertEquals(setOf("voices/en.onnx"), later.mapNotNull { FakeSession.filePath(it.url) }.toSet())
        library.close()
    }

    /** A joined file that was never marked as checked is hashed again, not fetched again, when its size is right. */
    @Test
    fun testAJoinedFileWithoutItsMarkIsCheckedAgainNotFetched() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val first = File(partFolder(card), ".f00000").apply { mkdirs() }
        File(first, "model.gguf").writeBytes(parts[0].payload)

        val fake = fake(parts)
        val library = makeLibrary(fake)
        library.load(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
        assertEquals(
            setOf("voices/en.onnx", "hearing/model.bin"),
            fake.calls.mapNotNull { FakeSession.filePath(it.url) }.toSet(),
        )
        library.close()
    }

    /** A joined file of the right size but the wrong content is thrown away and fetched again, only it. */
    @Test
    fun testAJoinedFileWithTheWrongContentIsFetchedAgain() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val first = File(partFolder(card), ".f00000").apply { mkdirs() }
        File(first, "model.gguf").writeBytes(ByteArray(32) { 9 })

        val fake = fake(parts)
        val library = makeLibrary(fake)
        try {
            library.load(card)
            fail("The load should have failed.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.WrongFile, failure)
        }
        assertFalse(first.exists())

        val before = fake.calls.size
        library.load(card)
        assertEquals(PhoneModelState.Ready, library.state(card))
        val later = fake.calls.drop(before)
        assertEquals(setOf("speech.gguf"), later.mapNotNull { FakeSession.filePath(it.url) }.toSet())
        library.close()
    }

    @Test
    fun testDeleteFreesEveryFile() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts)
        val library = makeLibrary(fake)
        library.load(card)

        val before = library.usedBytes()
        assertTrue(before > 96)
        library.delete(card)
        assertEquals(0L, library.usedBytes())
        assertEquals(PhoneModelState.None, library.state(card))
        assertNull(library.folder(card))
        library.close()
    }

    @Test
    fun testAFileRemovedLaterMeansNotReady() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts)
        val library = makeLibrary(fake)
        library.load(card)
        File(readyFolder(card), "hearing/model.bin").delete()

        assertEquals(
            "A model with a file gone is not ready, even when it was ready a moment ago.",
            PhoneModelState.None,
            library.state(card),
        )
        assertNull(library.folder(card))
        assertNull(library.path(card))

        val fresh = PhoneLibrary(folder, fake, pieceBytes = 16)
        assertEquals(PhoneModelState.None, fresh.state(card))
        assertNull(fresh.folder(card))
        fresh.close()
        library.close()
    }

    @Test
    fun testTwoAppsDoNotLoadTheSameFilesAtOnce() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts).apply {
            holdPaths = parts.map { it.path }.toSet()
            startHolding()
        }
        val first = makeLibrary(fake)
        val second = PhoneLibrary(folder, fake, pieceBytes = 16, who = "other-app")

        val load = async(Dispatchers.Default) { first.load(card) }
        waitUntil { fake.heldCount > 0 }
        try {
            second.load(card)
            fail("The second app should have been refused.")
        } catch (failure: PhoneModelFailure) {
            assertEquals(PhoneModelFailure.Other("Another app is getting this model."), failure)
        }
        fake.releaseAll()
        load.await()
        assertEquals(PhoneModelState.Ready, first.state(card))
        first.close()
        second.close()
    }

    // MARK: - Refusals

    @Test
    fun testACardWhoseSumOrHashDoesNotFitIsRefused() = runBlocking {
        val parts = threeParts()
        val files = parts.map(::file)
        val sum = files.sumOf { it.bytes }
        val goodHash = PhoneModelCard.sha256(files)
        val words = "The model's card does not match its files."
        val fake = fake(parts)

        fun card(bytes: Long, sha256: String) = PhoneModelCard(
            name = "Voice model",
            maker = "Test maker",
            country = "Test country",
            licence = "MIT",
            repo = "test/voice-kit",
            commit = commit,
            file = "",
            bytes = bytes,
            sha256 = sha256,
            usesTools = false,
            files = files,
        )

        val badCards = listOf(
            card(bytes = sum - 1, sha256 = goodHash),
            card(bytes = sum + 1, sha256 = goodHash),
            card(bytes = sum, sha256 = "0".repeat(64)),
        )
        for (bad in badCards) {
            val library = makeLibrary(fake)
            try {
                library.load(bad)
                fail("The card should have been refused.")
            } catch (failure: PhoneModelFailure) {
                assertEquals(PhoneModelFailure.Other(words), failure)
            }
            assertEquals(PhoneModelState.Failed(PhoneModelFailure.Other(words)), library.state(bad))
            assertTrue(fake.calls.isEmpty())
            library.close()
        }
    }

    @Test
    fun testEveryBadPathIsRefused() = runBlocking {
        val words = "A file of the model has a name the library cannot use."
        val badPaths = listOf(
            "", "/absolute.gguf", "../up.gguf", "voices/../../up.gguf", "back\\slash.gguf",
            ".hidden.gguf", "voices/.hidden", "about.json", "loading.json", "About.json", "Loading.JSON",
            "voices//en.onnx",
        )
        for (path in badPaths) {
            val parts = listOf(part(path, 0))
            val card = makeCard(parts)
            val fake = fake(parts)
            val library = makeLibrary(fake)
            try {
                library.load(card)
                fail("The path " + path + " should have been refused.")
            } catch (failure: PhoneModelFailure) {
                assertEquals(path, PhoneModelFailure.Other(words), failure)
            }
            assertTrue(path, fake.calls.isEmpty())
            val state = library.state(card)
            assertTrue("Expected a failure for " + path + ", saw " + state + ".", state is PhoneModelState.Failed)
            library.close()
        }

        val doubles = listOf(listOf("voice.gguf", "voice.gguf"), listOf("Voice.gguf", "voice.gguf"))
        for (paths in doubles) {
            val parts = listOf(part(paths[0], 0), part(paths[1], 32))
            val card = makeCard(parts)
            val fake = fake(parts)
            val library = makeLibrary(fake)
            try {
                library.load(card)
                fail("The two paths " + paths + " should have been refused.")
            } catch (failure: PhoneModelFailure) {
                assertEquals(PhoneModelFailure.Other(words), failure)
            }
            assertTrue(fake.calls.isEmpty())
            library.close()
        }
    }

    /** Each piece goes as soon as it is written into its file, so no file is ever here twice. */
    @Test
    fun testFreeRoomCountsOnlyWhatIsMissing() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts).apply { free = 1024 }
        val library = makeLibrary(fake)
        val needed = card.bytes + PhoneLibrary.spareBytes

        try {
            library.load(card)
            fail("The load should have failed.")
        } catch (failure: PhoneModelFailure) {
            assertTrue("Expected a space failure, saw " + failure + ".", failure is PhoneModelFailure.NoSpace)
            val noSpace = failure as PhoneModelFailure.NoSpace
            assertEquals(needed, noSpace.needed)
            assertEquals(1024L, noSpace.free)
        }
        assertEquals(
            PhoneModelState.Failed(PhoneModelFailure.NoSpace(needed = needed, free = 1024)),
            library.state(card),
        )
        library.close()
    }

    // MARK: - Addresses, secrets and the old JSON

    @Test
    fun testTheListHashIsTheWrittenLines() {
        val files = listOf(
            PhoneModelFile(path = "b.bin", bytes = 2, sha256 = "BB"),
            PhoneModelFile(path = "a.bin", bytes = 1, sha256 = "AA", repo = "other/repo", commit = "c1"),
        )
        val text = "a.bin aa 1 other/repo c1\nb.bin bb 2"
        val expected = hash(text.toByteArray())
        assertEquals(expected, PhoneModelCard.sha256(files))
        assertEquals(
            "5df20000df356af55784f010445d5c148de4bdc4a2832f0e994cd3cd72addd46",
            PhoneModelCard.sha256(files),
        )
        assertEquals(
            "The order of the list does not matter.",
            expected,
            PhoneModelCard.sha256(files.reversed()),
        )

        // A file may give a commit without a repo; the line carries it all the same.
        val commitOnly = listOf(PhoneModelFile(path = "c.bin", bytes = 3, sha256 = "CC", commit = "c2"))
        assertEquals(hash("c.bin cc 3 c2".toByteArray()), PhoneModelCard.sha256(commitOnly))
    }

    @Test
    fun testTheListHashSortsByCodePoint() {
        // U+FFFD sorts before U+1F600 by code point, after its high surrogate by UTF-16 unit.
        val smile = PhoneModelFile(path = "a\uD83D\uDE00", bytes = 1, sha256 = "AA")
        val replacement = PhoneModelFile(path = "a\uFFFD", bytes = 2, sha256 = "BB")
        val text = "a\uFFFD bb 2\na\uD83D\uDE00 aa 1"
        assertEquals(hash(text.toByteArray()), PhoneModelCard.sha256(listOf(smile, replacement)))
    }

    @Test
    fun testAFileFromAnotherRepoAsksItsOwnAddress() = runBlocking {
        val otherCommit = "b".repeat(40)
        val parts = threeParts().toMutableList()
        parts[1] = parts[1].copy(repo = "voice/maker", commit = otherCommit)
        val card = makeCard(parts)
        val fake = fake(parts)
        val library = makeLibrary(fake)
        library.load(card)

        val call = fake.calls.firstOrNull { FakeSession.filePath(it.url) == "voices/en.onnx" }
        assertNotNull(call)
        assertEquals("huggingface.co", call!!.url.host)
        assertEquals("/voice/maker/resolve/" + otherCommit + "/voices/en.onnx", call.url.encodedPath)
        val own = fake.calls.first { FakeSession.filePath(it.url) == "speech.gguf" }
        assertEquals("/test/voice-kit/resolve/" + commit + "/speech.gguf", own.url.encodedPath)
        library.close()
    }

    @Test
    fun testAFileIsAskedByItsOwnNameAndKeptUnderOurs() = runBlocking {
        val parts = threeParts().toMutableList()
        parts[1] = parts[1].copy(from = "maker/casual.wav")
        val card = makeCard(parts)
        // The website knows the file by its own name only.
        val website = parts.mapIndexed { index, part ->
            if (index == 1) part.copy(path = "maker/casual.wav") else part
        }
        val library = makeLibrary(fake(website))
        library.load(card)

        val ready = library.folder(card)
        assertNotNull(ready)
        assertArrayEquals(parts[1].payload, File(ready!!, "voices/en.onnx").readBytes())

        val renamed = PhoneModelFile(path = "c.bin", bytes = 3, sha256 = "CC", from = "maker/c.bin")
        assertEquals(hash("c.bin cc 3 maker/c.bin".toByteArray()), PhoneModelCard.sha256(listOf(renamed)))
        library.close()
    }

    @Test
    fun testAFileWithARepoOnlyUsesTheCardsCommit() = runBlocking {
        val parts = threeParts().toMutableList()
        parts[1] = parts[1].copy(repo = "voice/maker")
        val card = makeCard(parts)
        val fake = fake(parts)
        val library = makeLibrary(fake)
        library.load(card)
        val call = fake.calls.first { FakeSession.filePath(it.url) == "voices/en.onnx" }
        assertEquals("/voice/maker/resolve/" + commit + "/voices/en.onnx", call.url.encodedPath)
        library.close()
    }

    @Test
    fun testTheSecretGoesOnlyToHuggingFaceForEveryFile() = runBlocking {
        val parts = threeParts()
        val card = makeCard(parts)
        val fake = fake(parts)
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
        assertEquals(PhoneModelState.Ready, library.state(card))
        library.close()
    }

    @Test
    fun testOldJSONWithoutFilesReadsAndWritesAsBefore() {
        val text = "{\"name\":\"Old model\",\"maker\":\"Test maker\",\"country\":\"Test country\"," +
            "\"licence\":\"MIT\",\"repo\":\"test/model-GGUF\",\"commit\":\"" + "a".repeat(40) + "\"," +
            "\"file\":\"model.gguf\",\"bytes\":64,\"sha256\":\"" + "1".repeat(64) + "\"," +
            "\"usesTools\":false}"
        val card = Json.decodeFromString(PhoneModelCard.serializer(), text)
        assertNull(card.files)
        assertEquals("Old model", card.name)
        assertEquals(64L, card.bytes)
        assertEquals("1".repeat(64), card.sha256)

        val written = Json { encodeDefaults = true }.encodeToString(PhoneModelCard.serializer(), card)
        assertEquals("A card of one file writes the same bytes as before.", text, written)

        val list = Json.decodeFromString(ListSerializer(PhoneModelCard.serializer()), "[" + text + "]")
        assertEquals(listOf(card), list)
    }

    @Test
    fun testAFileWritesOnlyTheNamesItHas() {
        val plain = PhoneModelFile(path = "a.bin", bytes = 1, sha256 = "AA")
        assertEquals(
            "{\"path\":\"a.bin\",\"bytes\":1,\"sha256\":\"AA\"}",
            Json { encodeDefaults = true }.encodeToString(PhoneModelFile.serializer(), plain),
        )
        val full = PhoneModelFile(
            path = "c.bin",
            bytes = 3,
            sha256 = "CC",
            repo = "other/repo",
            commit = "c1",
            from = "maker/c.bin",
        )
        assertEquals(
            "{\"path\":\"c.bin\",\"bytes\":3,\"sha256\":\"CC\",\"repo\":\"other/repo\"," +
                "\"commit\":\"c1\",\"from\":\"maker/c.bin\"}",
            Json { encodeDefaults = true }.encodeToString(PhoneModelFile.serializer(), full),
        )
    }

    @Test
    fun testTheAboutFileOfOneFileIsWrittenAsBefore() = runBlocking {
        val payload = ByteArray(32) { it.toByte() }
        val card = PhoneModelCard(
            name = "Old model",
            maker = "Test maker",
            country = "Test country",
            licence = "MIT",
            repo = "test/model-GGUF",
            commit = commit,
            file = "model.gguf",
            bytes = payload.size.toLong(),
            sha256 = hash(payload),
            usesTools = false,
        )
        val fake = FakeSession().apply { this.payload = payload }
        val library = makeLibrary(fake)
        library.load(card)

        val text = File(readyFolder(card), "about.json").readText()
        val expected = "{\"name\":\"Old model\",\"maker\":\"Test maker\",\"country\":\"Test country\"," +
            "\"licence\":\"MIT\",\"repo\":\"test/model-GGUF\",\"commit\":\"" + commit + "\"," +
            "\"file\":\"model.gguf\",\"bytes\":32,\"sha256\":\"" + hash(payload) + "\"," +
            "\"usesTools\":false}"
        assertEquals(expected, text)
        library.close()
    }

    /** The card is written by hand, and the list is the one every program of ours reads. */
    @Test
    fun theVoicesCardIsTheSharedList() {
        val list = Json.parseToJsonElement(File("../../shared/local-voice.json").readText()).jsonObject
        val card = PhoneModelCard.voices.single()
        assertNull(card.refusal())
        assertEquals(
            list.getValue("files").jsonArray.map { file ->
                fun said(key: String) = file.jsonObject.getValue(key).jsonPrimitive.content
                listOf(said("name"), said("url"), said("bytes"), said("sha256"))
            },
            card.files.orEmpty().map {
                val address = "https://huggingface.co/${it.repo ?: card.repo}/resolve/${it.commit ?: card.commit}/${it.from ?: it.path}"
                listOf(it.path, address, it.bytes.toString(), it.sha256)
            },
        )
    }

    companion object {
        private val commit = "a".repeat(40)

        private fun hash(data: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(data)
            .joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }
    }
}
