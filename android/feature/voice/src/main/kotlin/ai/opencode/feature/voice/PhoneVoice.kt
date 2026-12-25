// OpenRho origin: iOS `PhoneVoice`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.shared
import ai.opencode.local.ThisPhone
import ai.opencode.localvoice.LocalVoice
import ai.opencode.phone.PhoneModelCard
import ai.opencode.phone.voices
import ai.opencode.server.OpenCodeServer
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * The voice a person downloaded, reading answers on the phone itself (nothing leaves it). Listen picks it by [ID], like
 * one of Android's own voices.
 */
object PhoneVoice {
    const val ID = "on-this-phone:alba"
    const val NAME = "Alba"

    /** A sentence can take longer to make than to say: this many are made ahead. */
    const val AHEAD = 3

    /** What a reading needs to know of it; the sound comes from [live]. */
    val pick = VoiceMakerPick(maker = "this-phone", makerName = NAME, model = "alba", modelName = NAME)
    val phone = OpenCodeServer(url = "", username = "", password = "")

    val live: ComputerSpeechClient by lazy { client(::say) }

    /** A reading's client that only speaks. */
    fun client(say: suspend (String) -> VoiceSpeechClip): ComputerSpeechClient =
        ComputerSpeechClient(speak = { _, request -> say(request.text) })

    /** The files of the voice, when all of them are on the phone. */
    suspend fun folder(): File? = dependency(ThisPhone).library.folder(PhoneModelCard.voices.first())

    fun clip(samples: FloatArray, sampleRate: Int): VoiceSpeechClip {
        val pcm = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (sample in samples) pcm.putShort((sample.coerceIn(-1f, 1f) * Short.MAX_VALUE).toInt().toShort())
        return VoiceSpeechClip(audio = pcm.array(), format = "pcm", sampleRate = sampleRate, channels = 1)
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val turn = Mutex()
    private var voice: LocalVoice? = null
    private var leaving: Job? = null

    /** Loading takes seconds and a fifth of a gigabyte: the voice stays for the next sentence, and goes a minute after the last. */
    private suspend fun say(text: String): VoiceSpeechClip = turn.withLock {
        val folder = folder()
        if (folder == null) {
            // Deleted since it was picked: Android's voice reads again.
            shared(VoiceSharedKeys.listenVoice).update { if (it == ID) null else it }
            throw VoiceSpeechError.Broken
        }
        leaving?.cancel()
        try {
            withContext(Dispatchers.Default) {
                val reader = currentCoroutineContext()
                val loaded = voice ?: LocalVoice(folder).also { voice = it }
                val speech = loaded.speak(text) { reader.isActive }
                reader.ensureActive()
                if (speech.samples.isEmpty()) throw VoiceSpeechError.Broken
                clip(speech.samples, speech.sampleRate)
            }
        } finally {
            leaving = scope.launch {
                delay(1.minutes)
                turn.withLock {
                    voice?.close()
                    voice = null
                }
            }
        }
    }
}
