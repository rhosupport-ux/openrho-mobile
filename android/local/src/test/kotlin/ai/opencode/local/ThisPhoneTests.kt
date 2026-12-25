package ai.opencode.local

import ai.opencode.core.sharing.shared
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.core.testing.eventually
import ai.opencode.engine.PhoneEngine
import ai.opencode.phone.PhoneHTTPResult
import ai.opencode.phone.PhoneLibrary
import ai.opencode.phone.PhoneLibrarySession
import ai.opencode.phone.PhoneModelCard
import ai.opencode.phone.PhoneModelFile
import ai.opencode.phone.pickedPhoneModelCards
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.isThisPhone
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** When the phone stands in the server list, and which model answers. */
class ThisPhoneTests {
    @get:Rule val isolation = TestIsolationRule()

    @get:Rule val temporary = TemporaryFolder()

    private object NoNetwork : PhoneLibrarySession {
        override suspend fun perform(request: Request, writeBodyTo: File?, allowsCellular: Boolean): PhoneHTTPResult = error("Nothing is asked of the internet here")
        override suspend fun cancelDownloads(inFolder: File) = Unit
        override suspend fun freeBytes(inFolder: File) = Long.MAX_VALUE
        override suspend fun isOffline() = true
        override suspend fun isCellular() = false
    }

    private val models get() = File(temporary.root, "models")
    private val small = pickedPhoneModelCards.first()
    private val other = pickedPhoneModelCards[1]
    private val computer = OpenCodeServer(url = "http://10.0.0.4:4096", username = "opencode", password = "a", name = "Studio")

    private fun ready(card: PhoneModelCard) {
        val folder = File(models, card.sha256).apply { mkdirs() }
        File(folder, "model.gguf").writeText("a model")
        File(folder, "about.json").writeText(Json.encodeToString(PhoneModelCard.serializer(), card))
    }

    private fun voiceCard(): PhoneModelCard {
        val files = listOf(
            PhoneModelFile(path = "speech.gguf", bytes = 4, sha256 = "aa"),
            PhoneModelFile(path = "hearing/model.bin", bytes = 4, sha256 = "bb"),
        )
        return PhoneModelCard(
            name = "Voice model",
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
    }

    private fun readyVoice(card: PhoneModelCard) {
        val folder = File(models, card.sha256).apply { mkdirs() }
        for (file in card.files.orEmpty()) {
            val target = File(folder, file.path)
            target.parentFile?.mkdirs()
            target.writeBytes(ByteArray(file.bytes.toInt()))
        }
        File(folder, "about.json").writeText(Json.encodeToString(PhoneModelCard.serializer(), card))
    }

    private fun phone(hasEngine: Boolean = true): ThisPhone {
        val programs = temporary.newFolder()
        if (hasEngine) File(programs, "libllama-server.so").writeText("")
        return ThisPhone(
            models, File(temporary.root, "chats"), PhoneLibrary(models, NoNetwork), PhoneEngine(programs, temporary.root),
            CoroutineScope(SupervisorJob() + Dispatchers.Unconfined),
        )
    }

    private val servers get() = shared(ServerSharedKeys.savedServers)
    private val isListed get() = servers.value.any { it.isThisPhone }

    @Test fun standsInTheListFromTheFirstModelToTheLast() = runBlocking {
        servers.set(listOf(computer))
        ready(small)
        val phone = phone()
        phone.startIfUsed()
        assertTrue(eventually { isListed })
        assertEquals("Studio", servers.value.first().name)

        phone.library.delete(small)
        assertTrue(eventually { !isListed })
        assertEquals(listOf(computer), servers.value)
    }

    @Test fun staysWhileItsChatsAreOnScreen() = runBlocking {
        ready(small)
        val phone = phone()
        phone.start()
        assertTrue(eventually { isListed })
        shared(ServerSharedKeys.savedServer).set(thisPhoneServer())
        phone.library.delete(small)
        phone.use(null)
        assertTrue(isListed)
    }

    @Test fun nothingStartsForSomeoneWhoNeverOpenedThePage() {
        phone().startIfUsed()
        assertFalse(isListed)
        assertFalse(models.exists())
    }

    @Test fun aDeviceWithoutTheEngineIsNeverListed() = runBlocking {
        ready(small)
        val phone = phone(hasEngine = false)
        assertFalse(phone.canRun)
        phone.use(small.sha256)
        assertFalse(isListed)
    }

    @Test fun aReadyVoiceIsNoChatModelAndDoesNotListThePhone() = runBlocking {
        servers.set(listOf(computer))
        val card = voiceCard()
        readyVoice(card)
        val phone = phone()
        assertTrue("A voice of several files is no chat model.", phone.catalog().models.isEmpty())
        phone.start()
        delay(200)
        assertFalse("A voice of several files does not make the phone able to answer.", isListed)
        assertEquals(listOf(computer), servers.value)
    }

    @Test fun thePickedModelAnswersFirst() = runBlocking {
        ready(small)
        ready(other)
        val phone = phone()
        assertEquals(2, phone.catalog().models.size)
        phone.use(other.sha256)
        assertEquals(other.sha256, phone.catalog().defaultModel?.modelID)
        phone.library.delete(other)
        assertEquals(small.sha256, phone.catalog().defaultModel?.modelID)
    }
}
