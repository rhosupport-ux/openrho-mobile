// OpenRho origin: iOS `FreeCallMouth`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import android.content.Context
import android.media.AudioFormat
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale
import kotlin.time.Duration.Companion.seconds

/**
 * This phone's own voices as call audio. It goes through the call's engine rather than straight to the speaker, so
 * the echo canceller knows it and the microphone hears the person over it.
 */
class FreeCallMouth(
    /** The text as PCM16 mono 24 kHz, in `voice` (a name of Android's; null is the voice it picks). Empty: no sound. */
    val render: suspend (text: String, voice: String?) -> ByteArray,
    val close: suspend () -> Unit = {},
) {
    companion object Key : DependencyKey<FreeCallMouth> {
        override val liveValue by lazy {
            val voice = SystemVoice(dependency(AppContext))
            FreeCallMouth(render = voice::render, close = voice::close)
        }
        override val testValue get() = FreeCallMouth(render = { _, _ -> ByteArray(0) })
    }
}

/** One engine for a whole call; it renders one sentence at a time. */
private class SystemVoice(private val context: Context) {
    private val mutex = Mutex()
    private var speech: TextToSpeech? = null
    private var pieces = 0

    suspend fun render(text: String, voice: String?): ByteArray = mutex.withLock {
        val engine = speech ?: open()?.also { speech = it } ?: return ByteArray(0)
        val own = runCatching { engine.defaultVoice }.getOrNull()
        val picked = voice?.let { name -> runCatching { engine.voices }.getOrNull().orEmpty().firstOrNull { it.name == name } }
        runCatching { (picked ?: own)?.let(engine::setVoice) }
        val sound = write(engine, text)
        // A voice since removed from this phone, or one that fails, gives way to the system's own.
        if (sound.isNotEmpty() || picked == null || own == null) return sound
        runCatching { engine.setVoice(own) }
        write(engine, text)
    }

    suspend fun close() = mutex.withLock {
        speech?.shutdown()
        speech = null
    }

    private suspend fun open(): TextToSpeech? = withContext(Dispatchers.Main) {
        val ready = CompletableDeferred<Int>()
        val engine = TextToSpeech(context) { status -> Handler(Looper.getMainLooper()).post { ready.complete(status) } }
        if (withTimeoutOrNull(PATIENCE) { ready.await() } == TextToSpeech.SUCCESS) {
            runCatching { if (engine.voice == null) engine.language = Locale.getDefault() }
            engine
        } else {
            voiceLog.error("The phone's voice did not open")
            engine.shutdown()
            null
        }
    }

    private suspend fun write(engine: TextToSpeech, text: String): ByteArray {
        val id = "free-${++pieces}"
        val done = CompletableDeferred<ByteArray>()
        val sound = ByteArrayOutputStream()
        var rate = PCM.sampleRate.toInt()
        var encoding = AudioFormat.ENCODING_PCM_16BIT
        var channels = 1
        engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String) = Unit

            override fun onBeginSynthesis(utteranceId: String, sampleRateInHz: Int, audioFormat: Int, channelCount: Int) {
                if (utteranceId != id) return
                rate = sampleRateInHz
                encoding = audioFormat
                channels = channelCount
            }

            override fun onAudioAvailable(utteranceId: String, audio: ByteArray) {
                if (utteranceId == id) synchronized(sound) { sound.write(audio) }
            }

            override fun onDone(utteranceId: String) {
                if (utteranceId == id) done.complete(callAudio(synchronized(sound) { sound.toByteArray() }, encoding, channels, rate))
            }

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String) = onError(utteranceId, TextToSpeech.ERROR)

            override fun onError(utteranceId: String, errorCode: Int) {
                if (utteranceId != id) return
                voiceLog.error("The phone's voice failed ($errorCode)")
                done.complete(ByteArray(0))
            }
        })
        // Android renders to a file only; the sound is taken from the callbacks and the file goes again.
        val file = withContext(Dispatchers.IO) { File.createTempFile("spoken", ".wav", context.cacheDir) }
        return try {
            if (engine.synthesizeToFile(text, null, file, id) != TextToSpeech.SUCCESS) return ByteArray(0)
            withTimeoutOrNull(PATIENCE) { done.await() } ?: ByteArray(0).also { engine.stop() }
        } finally {
            withContext(kotlinx.coroutines.NonCancellable + Dispatchers.IO) { file.delete() }
        }
    }

    private companion object {
        val PATIENCE = 12.seconds
    }
}

/** An engine's sound as the call plays it: PCM16, mono, 24 kHz. */
internal fun callAudio(sound: ByteArray, encoding: Int, channels: Int, rate: Int): ByteArray {
    if (channels < 1 || rate <= 0) return ByteArray(0)
    val width = when (encoding) {
        AudioFormat.ENCODING_PCM_8BIT -> 1
        AudioFormat.ENCODING_PCM_FLOAT -> 4
        AudioFormat.ENCODING_PCM_16BIT -> 2
        else -> return ByteArray(0)
    }
    val buffer = java.nio.ByteBuffer.wrap(sound).order(java.nio.ByteOrder.LITTLE_ENDIAN)
    val frames = sound.size / width / channels
    if (frames == 0) return ByteArray(0)
    val mono = FloatArray(frames) { frame ->
        var sum = 0f
        for (channel in 0 until channels) {
            val at = (frame * channels + channel) * width
            sum += when (width) {
                1 -> ((sound[at].toInt() and 255) - 128) / 128f
                4 -> buffer.getFloat(at)
                else -> buffer.getShort(at) / 32_767f
            }
        }
        sum / channels
    }
    val target = PCM.sampleRate.toInt()
    if (rate == target) return PCM.data(mono)
    val count = (frames.toLong() * target / rate).toInt()
    return PCM.data(
        FloatArray(count) { index ->
            val position = index.toDouble() * rate / target
            val left = position.toInt().coerceAtMost(frames - 1)
            val right = (left + 1).coerceAtMost(frames - 1)
            val part = (position - left).toFloat()
            mono[left] * (1 - part) + mono[right] * part
        },
    )
}
