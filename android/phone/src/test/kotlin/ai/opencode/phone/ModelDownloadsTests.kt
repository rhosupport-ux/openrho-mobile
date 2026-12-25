package ai.opencode.phone

import android.app.Notification
import android.app.Service
import android.app.job.JobParameters
import android.content.Context
import android.content.Intent
import android.os.PersistableBundle
import java.io.File
import java.security.MessageDigest
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.util.ReflectionHelpers

/** The foreground work: the job service, the notification and the pause that keeps the pieces. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ModelDownloadsTests {
    private val context: Context get() = RuntimeEnvironment.getApplication()

    @After
    fun tearDown() {
        ModelDownloads.reset(context)
    }

    private fun makeCard(payload: ByteArray): PhoneModelCard {
        val hash = MessageDigest.getInstance("SHA-256").digest(payload)
            .joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }
        return PhoneModelCard(
            name = "Test model",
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

    private fun waitUntil(timeoutMillis: Long = 10_000, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMillis
        while (System.currentTimeMillis() < deadline) {
            if (condition()) return
            Thread.sleep(2)
        }
        fail("The test waited too long for something that did not happen.")
    }

    private fun pieceNames(folder: File, card: PhoneModelCard): Set<String> {
        val part = File(folder, card.sha256 + ".part")
        return part.list()?.filter { name -> name.isNotEmpty() && name.all { it.isDigit() } }?.toSet() ?: emptySet()
    }

    private fun hash(data: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(data)
        .joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }

    /** A card of many small files, and the bytes of each file by its path. */
    private fun makeFilesCard(count: Int): Pair<PhoneModelCard, Map<String, ByteArray>> {
        val payloads = (0 until count).associate { index ->
            "parts/f%02d.bin".format(index) to ByteArray(8) { (it + index).toByte() }
        }
        val files = payloads.map { (path, payload) ->
            PhoneModelFile(path = path, bytes = payload.size.toLong(), sha256 = hash(payload))
        }
        val card = PhoneModelCard(
            name = "Sixty files",
            maker = "Test maker",
            country = "Test country",
            licence = "MIT",
            repo = "test/voice-kit",
            commit = "a".repeat(40),
            file = "",
            bytes = files.sumOf { it.bytes },
            sha256 = PhoneModelCard.sha256(files),
            usesTools = false,
            files = files,
        )
        return card to payloads
    }

    @Test
    fun testPercentInTheNotification() {
        val card = makeCard(ByteArray(100))
        val notification = ModelDownloads.notification(
            context,
            card,
            PhoneModelState.Loading(done = 42, of = 100),
        )
        val shadow = shadowOf(notification)
        assertEquals(card.name, shadow.contentTitle.toString())
        assertEquals("42%", shadow.contentText.toString())
        assertEquals(42, shadow.progress)
        assertEquals(100, shadow.max)
        assertEquals("Pause", notification.actions.first().title.toString())
        assertTrue(notification.flags and Notification.FLAG_ONGOING_EVENT != 0)
    }

    @Test
    fun testTheAppsLibrarySeesTheDownload() {
        val payload = ByteArray(96) { it.toByte() }
        val card = makeCard(payload)
        val folder = PhoneLibraryFiles.folder(context)
        val fake = FakeSession().apply {
            this.payload = payload
            holdFromByte = 48
            startHolding()
        }
        ModelDownloads.sessionFactory = { fake }
        ModelDownloads.pieceBytes = 16
        val library = PhoneLibrary(folder, fake, pieceBytes = 16, who = context.packageName)
        assertEquals(null, ModelDownloads.downloading.value)
        ModelDownloads.start(context, card, library = library)
        assertEquals(card.sha256, ModelDownloads.downloading.value)
        val service = Robolectric.buildService(ModelDownloadJobService::class.java).create().get()
        val params = ReflectionHelpers.callConstructor(JobParameters::class.java)
        assertTrue(service.onStartJob(params))

        waitUntil { runBlocking { library.state(card) } == PhoneModelState.Loading(done = 48, of = 96) }
        assertFalse(service.onStopJob(params))
        waitUntil { runBlocking { library.state(card) } == PhoneModelState.Paused(done = 48, of = 96) }
        waitUntil { ModelDownloads.downloading.value == null }
        library.close()
    }

    @Test
    fun testSixtyFileCardPassesToTheJobAndTheService() {
        ModelDownloads.reset(context)
        val (card, _) = makeFilesCard(60)
        val text = ModelDownloads.cardJson(card)

        val job = PersistableBundle().apply {
            putString(ModelDownloads.EXTRA_CARD, text)
            putBoolean(ModelDownloads.EXTRA_ALLOWS_CELLULAR, true)
        }
        val fromJob = ModelDownloads.command(
            job.getString(ModelDownloads.EXTRA_CARD),
            job.getBoolean(ModelDownloads.EXTRA_ALLOWS_CELLULAR),
        )
        assertEquals(card, fromJob?.card)
        assertEquals(60, fromJob?.card?.files?.size ?: -1)

        val intent = Intent(context, ModelDownloadService::class.java).apply {
            setAction(ModelDownloads.ACTION_START)
            putExtra(ModelDownloads.EXTRA_CARD, text)
            putExtra(ModelDownloads.EXTRA_ALLOWS_CELLULAR, true)
        }
        val fromService = ModelDownloads.command(
            intent.getStringExtra(ModelDownloads.EXTRA_CARD),
            intent.getBooleanExtra(ModelDownloads.EXTRA_ALLOWS_CELLULAR, false),
        )
        assertEquals(card, fromService?.card)
        assertEquals(60, fromService?.card?.files?.size ?: -1)
    }

    @Test
    fun testSixtyFilesArriveThroughTheService() {
        ModelDownloads.reset(context)
        val (card, payloads) = makeFilesCard(60)
        val folder = PhoneLibraryFiles.folder(context)
        val fake = FakeSession().apply { this.payloads = payloads }
        ModelDownloads.sessionFactory = { fake }
        ModelDownloads.pieceBytes = 16
        val watcher = PhoneLibrary(folder, fake, pieceBytes = 16, who = context.packageName)
        val intent = Intent(context, ModelDownloadService::class.java).apply {
            setAction(ModelDownloads.ACTION_START)
            putExtra(ModelDownloads.EXTRA_CARD, ModelDownloads.cardJson(card))
            putExtra(ModelDownloads.EXTRA_ALLOWS_CELLULAR, true)
        }
        val service = Robolectric.buildService(ModelDownloadService::class.java).create().get()
        assertEquals(Service.START_NOT_STICKY, service.onStartCommand(intent, 0, 1))

        waitUntil { runBlocking { watcher.state(card) } == PhoneModelState.Ready }
        for ((path, payload) in payloads) {
            assertArrayEquals(path, payload, File(File(folder, card.sha256), path).readBytes())
        }
        watcher.close()
    }

    @Test
    fun testStopOfTheJobKeepsThePieces() {
        val payload = ByteArray(96) { it.toByte() }
        val card = makeCard(payload)
        val folder = PhoneLibraryFiles.folder(context)
        val fake = FakeSession().apply {
            this.payload = payload
            holdFromByte = 48
            startHolding()
        }
        ModelDownloads.sessionFactory = { fake }
        ModelDownloads.pieceBytes = 16

        ModelDownloads.start(context, card)
        val service = Robolectric.buildService(ModelDownloadJobService::class.java).create().get()
        val params = ReflectionHelpers.callConstructor(JobParameters::class.java)
        assertTrue(service.onStartJob(params))

        waitUntil { fake.heldCount == 3 && pieceNames(folder, card).size == 3 }
        assertFalse(service.onStopJob(params))
        assertFalse(ModelDownloads.isRunning())

        val library = PhoneLibrary(folder, fake, pieceBytes = 16, who = context.packageName)
        waitUntil {
            runBlocking { library.state(card) } == PhoneModelState.Paused(done = 48, of = 96)
        }
        assertEquals(setOf("00000", "00001", "00002"), pieceNames(folder, card))
    }
}
