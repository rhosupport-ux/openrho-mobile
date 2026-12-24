// OpenRho origin: iOS `FreeCallEars`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.DependencyValues
import ai.opencode.core.dependencies.asContextElement
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.strings.localized
import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.FileOutputStream
import java.io.IOException
import java.util.Locale
import java.util.concurrent.Executor
import kotlin.coroutines.resume
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/** The call's hearing: microphone audio in, words out, on this phone wherever it can. */
class FreeCallEars(
    val open: suspend () -> Hearing,
    /** Whether speech never leaves this phone while it is turned into words. */
    val staysHere: suspend () -> Boolean,
) {
    /** The words of this stretch. One that isn't final is replaced by the next. */
    data class Heard(val text: String, val isFinal: Boolean)

    class Hearing(
        /** Fails when this phone can't hear. */
        val heard: Flow<Heard>,
        /** PCM16 mono 24 kHz, as the call captures it. */
        val hear: suspend (ByteArray) -> Unit,
        /** Makes the words so far final. */
        val settle: suspend () -> Unit,
        val stop: suspend () -> Unit,
    )

    companion object Key : DependencyKey<FreeCallEars> {
        override val liveValue by lazy {
            val context = dependency(AppContext)
            FreeCallEars(
                open = {
                    val language = SpokenLanguage.of(context) ?: throw FreeCallError.CannotHear
                    PhoneEars(context, language).open()
                },
                staysHere = { SpokenLanguage.of(context)?.onDevice ?: false },
            )
        }
        override val testValue get() = FreeCallEars(open = { Hearing(emptyFlow(), {}, {}, {}) }, staysHere = { true })
    }
}

sealed class FreeCallError(message: String) : Exception(message) {
    data object CannotHear : FreeCallError("This phone can’t turn speech into words right now. Try again in a moment.") {
        override fun getLocalizedMessage(): String = localized(R.string.voice_free_cannot_hear)
    }
}

/** The language the phone hears in, and whether it does so by itself. A call never starts a download. */
private data class SpokenLanguage(val tag: String, val onDevice: Boolean) {
    companion object {
        suspend fun of(context: Context): SpokenLanguage? = withContext(Dispatchers.Main) {
            val tag = Locale.getDefault().toLanguageTag()
            if (SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) {
                val installed = support(context)?.installedOnDeviceLanguages.orEmpty()
                val here = installed.firstOrNull { it.equals(tag, ignoreCase = true) }
                    ?: installed.firstOrNull { Locale.forLanguageTag(it).language == Locale.getDefault().language }
                if (here != null) return@withContext SpokenLanguage(here, onDevice = true)
            }
            if (SpeechRecognizer.isRecognitionAvailable(context)) SpokenLanguage(tag, onDevice = false) else null
        }

        private suspend fun support(context: Context): RecognitionSupport? {
            val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            return try {
                withTimeoutOrNull(3.seconds) {
                    suspendCancellableCoroutine { continuation ->
                        recognizer.checkRecognitionSupport(
                            Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH),
                            Executor(Handler(Looper.getMainLooper())::post),
                            object : RecognitionSupportCallback {
                                override fun onSupportResult(recognitionSupport: RecognitionSupport) {
                                    if (continuation.isActive) continuation.resume(recognitionSupport)
                                }

                                override fun onError(error: Int) {
                                    if (continuation.isActive) continuation.resume(null)
                                }
                            },
                        )
                    }
                }
            } finally {
                recognizer.destroy()
            }
        }
    }
}

/**
 * Android's speech recognition, fed with the call's own echo-cancelled sound. One request hears one turn; the next
 * begins once it has ended, for a phone runs one at a time, and hears what was said in between.
 * Everything here runs on the main thread, as `SpeechRecognizer` requires.
 */
private class PhoneEars(private val context: Context, private val language: SpokenLanguage) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main + DependencyValues.current.asContextElement())
    private val clock = dependency(Clock)
    private val heard = Channel<FreeCallEars.Heard>(Channel.UNLIMITED)
    private var recognizer: SpeechRecognizer? = null
    private var pipe: Pipe? = null
    private var readEnd: ParcelFileDescriptor? = null
    private var number = 0
    private val waiting = ArrayDeque<ByteArray>()
    private var began: Duration = Duration.ZERO
    private var lateEnd: Job? = null

    /** Requests in a row that failed before they heard a word: silence does that, and so does a recognizer that can't. */
    private var failures = 0
    private var isOver = false

    suspend fun open(): FreeCallEars.Hearing = withContext(Dispatchers.Main) {
        begin()
        FreeCallEars.Hearing(
            heard = heard.consumeAsFlow(),
            hear = { chunk -> withContext(Dispatchers.Main) { hear(chunk) } },
            settle = { withContext(Dispatchers.Main) { settle() } },
            stop = { withContext(Dispatchers.Main) { stop() } },
        )
    }

    private fun begin() {
        if (isOver) return
        val request = ++number
        began = clock.now()
        val recognizer = if (language.onDevice) {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        } else {
            SpeechRecognizer.createSpeechRecognizer(context)
        }
        this.recognizer = recognizer
        val (read, write) = ParcelFileDescriptor.createPipe().let { it[0] to it[1] }
        readEnd = read
        pipe = Pipe(write)
        recognizer.setRecognitionListener(Listener(request))
        recognizer.startListening(
            Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language.tag)
                .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, language.onDevice)
                .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, read)
                .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, 16_000)
                .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE),
        )
        while (true) pipe?.write(waiting.removeFirstOrNull() ?: break)
    }

    private fun hear(chunk: ByteArray) {
        if (isOver) return
        val pipe = pipe
        if (pipe != null) {
            pipe.write(chunk)
        } else {
            waiting.addLast(chunk)
            while (waiting.size > MOST_WAITING) waiting.removeFirst()
        }
    }

    private fun settle() {
        val ending = pipe ?: return
        pipe = null
        ending.finish()
        val request = number
        lateEnd?.cancel()
        lateEnd = scope.launch {
            clock.sleep(LONGEST_END)
            if (request == number) ended(request, failed = false)
        }
    }

    private fun take(request: Int, text: String?, isFinal: Boolean) {
        if (isOver || request != number || text.isNullOrBlank()) return
        failures = 0
        heard.trySend(FreeCallEars.Heard(text.trim(), isFinal))
    }

    private fun ended(request: Int, failed: Boolean) {
        if (isOver || request != number) return
        if (failed) {
            failures = if (clock.now() - began < 1.seconds) failures + 1 else 0
            if (failures >= MOST_FAILURES) {
                heard.close(FreeCallError.CannotHear)
                return stop()
            }
        }
        letGo()
        begin()
    }

    private fun letGo() {
        lateEnd?.cancel()
        lateEnd = null
        pipe?.close()
        pipe = null
        recognizer?.destroy()
        recognizer = null
        runCatching { readEnd?.close() }
        readEnd = null
    }

    private fun stop() {
        if (isOver) return
        isOver = true
        letGo()
        waiting.clear()
        heard.close()
        scope.cancel()
    }

    private inner class Listener(private val request: Int) : RecognitionListener {
        private fun text(bundle: Bundle?): String? = bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()

        override fun onPartialResults(partialResults: Bundle?) = take(request, text(partialResults), isFinal = false)
        override fun onSegmentResults(segmentResults: Bundle) = take(request, text(segmentResults), isFinal = true)
        override fun onEndOfSegmentedSession() = ended(request, failed = false)

        override fun onResults(results: Bundle?) {
            take(request, text(results), isFinal = true)
            ended(request, failed = false)
        }

        override fun onError(error: Int) {
            if (error != SpeechRecognizer.ERROR_NO_MATCH && error != SpeechRecognizer.ERROR_SPEECH_TIMEOUT) {
                voiceLog.error("The phone's hearing failed ($error, onDevice=${language.onDevice})")
            }
            ended(request, failed = true)
        }

        override fun onReadyForSpeech(params: Bundle?) = Unit
        override fun onBeginningOfSpeech() = Unit
        override fun onRmsChanged(rmsdB: Float) = Unit
        override fun onBufferReceived(buffer: ByteArray?) = Unit
        override fun onEndOfSpeech() = Unit
        override fun onEvent(eventType: Int, params: Bundle?) = Unit
    }

    private companion object {
        const val MOST_FAILURES = 5

        /** Ten seconds of 100 ms chunks. */
        const val MOST_WAITING = 100
        val LONGEST_END = 2.seconds
    }

    /** The call's sound into one request, off the main thread: a recognizer may read slowly. */
    private inner class Pipe(private val descriptor: ParcelFileDescriptor) {
        private val chunks = Channel<ByteArray>(Channel.UNLIMITED)
        private val resampler = GeminiPCMResampler()

        init {
            scope.launch(Dispatchers.IO) {
                try {
                    FileOutputStream(descriptor.fileDescriptor).use { stream ->
                        for (chunk in chunks) stream.write(resampler.downsample24kTo16k(chunk))
                    }
                } catch (_: IOException) {
                    // The recognizer closed its end; its listener says how it ended.
                } finally {
                    runCatching { descriptor.close() }
                }
            }
        }

        fun write(chunk: ByteArray) { chunks.trySend(chunk) }
        fun finish() { chunks.close() }
        fun close() { chunks.cancel() }
    }
}
