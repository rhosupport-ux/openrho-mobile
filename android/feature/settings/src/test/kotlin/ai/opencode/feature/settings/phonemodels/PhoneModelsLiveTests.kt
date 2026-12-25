package ai.opencode.feature.settings.phonemodels

import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.core.testing.eventually
import ai.opencode.phone.PhoneHTTPResult
import ai.opencode.phone.PhoneLibrary
import ai.opencode.phone.PhoneLibrarySession
import ai.opencode.phone.PhoneModelCard
import ai.opencode.phone.PhoneModelFailure
import ai.opencode.phone.PhoneModelState
import ai.opencode.phone.PhoneModelVerdict
import ai.opencode.phone.picked
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.launchIn
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * The page's live client over a pretend website: the found cards kept beside the models, one download at a
 * time, and the key's one road. Left out of the iPhone's tests: its background sessions, and another app's
 * claim on a file, since the folder belongs to this app alone here.
 */
class PhoneModelsLiveTests {
    @get:Rule val isolation = TestIsolationRule()
    @get:Rule val temporary = TemporaryFolder()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val website = FakeWebsite()
    private var isShown = CompletableDeferred(Unit)

    @After fun stop() = scope.cancel()

    /** Fetches with the library it was given, as `ModelDownloads` does, one at a time. */
    private inner class Downloader(private val library: PhoneLibrary) : PhoneModelDownloader {
        override val downloading = MutableStateFlow<String?>(null)
        val started = CopyOnWriteArrayList<String>()
        private var card: PhoneModelCard? = null

        override fun start(card: PhoneModelCard, allowsCellular: Boolean, token: String?) {
            started += card.name
            this.card = card
            downloading.value = card.id
            scope.launch {
                runCatching { library.load(card, allowsCellular, token) }
                downloading.compareAndSet(card.id, null)
            }
        }

        override suspend fun pause() {
            card?.let { library.pause(it) }
            downloading.value = null
        }
    }

    private inner class Phone(folder: File) {
        val library = PhoneLibrary(folder, website, who = "test")
        val downloader = Downloader(library)
        val live = PhoneModelsLiveLibrary(
            library, website, downloader, memory = { 8_000_000_000 }, appIsShown = { isShown.await() }, scope = scope,
        )
        private val seen = MutableStateFlow(PhoneModelStates())

        init {
            live.states().onEach { seen.value = it }.launchIn(scope)
        }

        val now: PhoneModelStates get() = seen.value

        suspend fun comes(what: String, id: String, check: (PhoneModelState?) -> Boolean) =
            assertTrue("$what, but it is ${now.states[id]}", eventually(wallClock = true) { check(now.states[id]) })

        /** Search, files, card: as the files sheet does. */
        suspend fun add(repo: String = "acme/Tiny-GGUF"): PhoneModelOffer {
            val hit = (live.search("tiny") as PhoneAnswer.Success).value.first { it.repo == repo }
            val details = (live.details(hit) as PhoneAnswer.Success).value
            return (live.addFound(hit, details.files.single(), details.commit) as PhoneAnswer.Success).value
        }
    }

    private val folder by lazy { temporary.newFolder("models") }

    @Test fun theCatalogIsTheOnesWeOfferInOrderWithALineEach() {
        val catalog = Phone(folder).live.catalog()
        assertEquals(PhoneModelCard.picked, catalog.map { it.card })
        assertTrue(catalog.all { it.purpose.isNotEmpty() && !it.isFound })
        assertEquals("A model without its own line reads like a found one", 0, catalog.count { it.purpose == "Answers questions." })
    }

    @Test fun theDetailsGiveEachFileItsVerdictAndTheFixedVersion() = runBlocking {
        val live = Phone(folder).live
        val hit = (live.search("tiny") as PhoneAnswer.Success).value.first()
        val details = (live.details(hit) as PhoneAnswer.Success).value
        assertEquals(FakeWebsite.COMMIT, details.commit)
        assertEquals("tiny.gguf", details.files.single().name)
        assertEquals(PhoneModelVerdict.Well, details.files.single().verdict)
    }

    @Test fun aFoundFileIsKeptComesBackAfterAReopenAndGoesWithItsFile() = runBlocking {
        val phone = Phone(folder)
        val offer = phone.add()
        assertEquals(offer, phone.live.catalog().last())
        assertEquals("The maker is the repo's owner, the country is never guessed", "acme" to "", offer.card.maker to offer.card.country)
        assertFalse("Connectors stay off for a found model", offer.card.usesTools)
        assertEquals(offer, Phone(folder).live.catalog().last())
        phone.live.delete(offer.id)
        assertFalse(offer in phone.live.catalog())
        assertFalse(offer in Phone(folder).live.catalog())
        assertFalse(File(folder, PhoneModelsLiveLibrary.FOUND_FILE).exists())
    }

    @Test fun aReadyFoundModelShowsAfterARestart() = runBlocking {
        val phone = Phone(folder)
        val offer = phone.add()
        phone.live.load(offer.card, allowsCellular = false)
        phone.comes("The found model becomes ready", offer.id) { it == PhoneModelState.Ready }
        Phone(folder).comes("It is ready after a restart", offer.id) { it == PhoneModelState.Ready }
    }

    @Test fun oneDownloadsAndTheOtherWaitsForIt() = runBlocking {
        val phone = Phone(folder)
        val tiny = phone.add()
        val other = phone.add("acme/Other-GGUF")
        website.gate = CompletableDeferred()
        phone.live.load(tiny.card, allowsCellular = false)
        phone.live.load(other.card, allowsCellular = false)
        assertTrue(eventually(wallClock = true) { phone.now.waitsFor == mapOf(other.id to "Tiny") })
        phone.comes("The one that waits reads as a download", other.id) { it == PhoneModelState.Loading(0, other.card.bytes) }
        assertEquals(listOf("Tiny"), phone.downloader.started)
        website.gate?.complete(Unit)
        phone.comes("Then the other gets its turn", other.id) { it == PhoneModelState.Ready }
        phone.comes("The first is ready too", tiny.id) { it == PhoneModelState.Ready }
        assertTrue(phone.now.waitsFor.isEmpty())
    }

    @Test fun pausingTheOneThatWaitsTakesItOutOfTheQueue() = runBlocking {
        val phone = Phone(folder)
        val tiny = phone.add()
        val other = phone.add("acme/Other-GGUF")
        website.gate = CompletableDeferred()
        phone.live.load(tiny.card, allowsCellular = false)
        phone.live.load(other.card, allowsCellular = false)
        assertTrue(eventually(wallClock = true) { other.id in phone.now.waitsFor })
        phone.live.pause(other.id)
        website.gate?.complete(Unit)
        phone.comes("The first becomes ready", tiny.id) { it == PhoneModelState.Ready }
        phone.comes("The other was never begun", other.id) { it == null || it == PhoneModelState.None }
        assertEquals(listOf("Tiny"), phone.downloader.started)
    }

    @Test fun theNextOneBeginsOnlyWhileTheAppIsShown() = runBlocking {
        isShown = CompletableDeferred()
        val phone = Phone(folder)
        val tiny = phone.add()
        phone.live.load(tiny.card, allowsCellular = false)
        phone.comes("It reads as a download", tiny.id) { it is PhoneModelState.Loading }
        assertTrue(phone.downloader.started.isEmpty())
        isShown.complete(Unit)
        phone.comes("It begins when the app is back", tiny.id) { it == PhoneModelState.Ready }
    }

    @Test fun withoutWiFiTheRowSaysSoInsteadOfWaiting() = runBlocking {
        val phone = Phone(folder)
        val tiny = phone.add()
        website.isMobile = true
        phone.live.load(tiny.card, allowsCellular = false)
        phone.comes("It needs Wi-Fi", tiny.id) { it == PhoneModelState.Failed(PhoneModelFailure.NeedsWiFi) }
        assertTrue(phone.downloader.started.isEmpty())
        phone.live.load(tiny.card, allowsCellular = true)
        phone.comes("After a yes it comes over mobile data", tiny.id) { it == PhoneModelState.Ready }
    }

    @Test fun theKeyGoesOnlyToHuggingFaceAndOnlyForAGatedRepo() = runBlocking {
        shared(SharedKeys.huggingFaceAPIKey).set("hf_test")
        val phone = Phone(folder)
        val free = phone.add()
        phone.live.load(free.card, allowsCellular = false)
        phone.comes("The free one is ready", free.id) { it == PhoneModelState.Ready }
        assertTrue("A free model's download carries no key", website.calls.all { it.second == null })

        website.gated += "acme/Other-GGUF"
        val gated = phone.add("acme/Other-GGUF")
        website.calls.clear()
        phone.live.load(gated.card, allowsCellular = false)
        phone.comes("The gated one is ready", gated.id) { it == PhoneModelState.Ready }
        val (site, host) = website.calls.partition { it.first.host == "huggingface.co" }
        assertTrue(site.isNotEmpty() && site.all { it.second == "Bearer hf_test" })
        assertTrue("The key never goes to the file host", host.isNotEmpty() && host.all { it.second == null })
    }

    @Test fun theKeyCheckSaysWhatHuggingFaceAnswers() = runBlocking {
        val live = Phone(folder).live
        assertEquals(PhoneKeyCheck.NoKey, live.keyCheck())
        shared(SharedKeys.huggingFaceAPIKey).set("hf_test")
        website.keyStatus = 401
        assertEquals(PhoneKeyCheck.WrongKey, live.keyCheck())
        website.keyStatus = 200
        assertEquals(PhoneKeyCheck.Works, live.keyCheck())
        website.isOffline = true
        assertEquals(PhoneKeyCheck.Offline, live.keyCheck())
    }
}

/** Hugging Face and its file host, with two tiny models. Remembers every address and the key it came with. */
private class FakeWebsite : PhoneLibrarySession {
    val calls = CopyOnWriteArrayList<Pair<HttpUrl, String?>>()
    val gated = CopyOnWriteArrayList<String>()

    @Volatile var isOffline = false

    @Volatile var isMobile = false

    @Volatile var keyStatus = 200

    /** Holds every file until it is completed. */
    @Volatile var gate: CompletableDeferred<Unit>? = null

    private val files = mapOf("acme/Tiny-GGUF" to ByteArray(64) { it.toByte() }, "acme/Other-GGUF" to ByteArray(80) { (it * 3).toByte() })

    override suspend fun perform(request: Request, writeBodyTo: File?, allowsCellular: Boolean): PhoneHTTPResult {
        val url = request.url
        calls += url to request.header("Authorization")
        val path = url.encodedPath
        fun json(text: String) = PhoneHTTPResult(200, emptyMap(), text.toByteArray(), url)
        val (repo, data) = files.entries.firstOrNull { it.key in path }?.toPair() ?: ("" to ByteArray(0))
        return when {
            path == "/api/whoami-v2" -> PhoneHTTPResult(keyStatus, emptyMap(), ByteArray(0), url)
            path == "/api/models" -> json(files.keys.joinToString(",", "[", "]") { """{"id":"$it","downloads":7,"gated":${it in gated}}""" })
            "/tree/" in path -> json("""[{"type":"file","path":"tiny.gguf","size":${data.size},"lfs":{"oid":"${sha(data)}","size":${data.size}}}]""")
            path.startsWith("/api/models/") -> json("""{"sha":"$COMMIT"}""")
            url.host == "huggingface.co" && repo in gated && request.header("Authorization") == null ->
                PhoneHTTPResult(401, mapOf("x-error-code" to "GatedRepo"), ByteArray(0), url)
            url.host == "huggingface.co" && writeBodyTo == null ->
                PhoneHTTPResult(302, mapOf("location" to "https://cdn.test$path"), ByteArray(0), url)
            else -> {
                gate?.await()
                writeBodyTo?.apply { parentFile?.mkdirs() }?.writeBytes(data)
                PhoneHTTPResult(206, emptyMap(), ByteArray(0), url)
            }
        }
    }

    override suspend fun cancelDownloads(inFolder: File) = Unit
    override suspend fun freeBytes(inFolder: File): Long = 100_000_000_000
    override suspend fun isOffline(): Boolean = isOffline
    override suspend fun isCellular(): Boolean = isMobile

    private fun sha(data: ByteArray) = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }

    companion object {
        const val COMMIT = "0123456789abcdef0123456789abcdef01234567"
    }
}
