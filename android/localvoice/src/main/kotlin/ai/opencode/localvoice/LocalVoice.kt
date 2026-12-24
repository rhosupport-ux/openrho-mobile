package ai.opencode.localvoice

import com.k2fsa.sherpa.onnx.GenerationConfig
import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsPocketModelConfig
import com.k2fsa.sherpa.onnx.WaveData
import com.k2fsa.sherpa.onnx.WaveReader
import java.io.File

/** One piece of speech: mono samples between -1 and 1. */
class Speech(val samples: FloatArray, val sampleRate: Int)

/**
 * A voice that speaks on the phone itself, with no network: Kyutai Pocket TTS on sherpa-onnx, read from the files the
 * person downloaded into [folder]. The same model and voice files the desktop app uses.
 *
 * Loading takes seconds and speaking takes longer, so neither belongs on the main thread. Load it once and keep it
 * ([Kept]) while a reading or a talk is open.
 */
class LocalVoice(private val folder: File, threads: Int = 2, private val steps: Int = STEPS) : AutoCloseable {
    private val engine: OfflineTts
    private val reference: WaveData
    private var closed = false

    /**
     * Seconds of sound for each second of making it, from the last [speak] on this phone. Under 1 the sound is made
     * slower than it plays: make it ahead of a reading, and do not offer this voice for a talk.
     */
    @Volatile
    var pace: Float? = null
        private set

    init {
        val missing = missing(folder)
        require(missing.isEmpty()) { "Voice files missing: ${missing.joinToString()}" }
        fun path(name: String) = File(folder, name).path
        val pocket = OfflineTtsPocketModelConfig(
            lmFlow = path("lm_flow.int8.onnx"),
            lmMain = path("lm_main.int8.onnx"),
            encoder = path("encoder.onnx"),
            decoder = path("decoder.int8.onnx"),
            textConditioner = path("text_conditioner.onnx"),
            vocabJson = path("vocab.json"),
            tokenScoresJson = path("token_scores.json"),
        )
        engine = OfflineTts(
            assetManager = null,
            config = OfflineTtsConfig(model = OfflineTtsModelConfig(pocket = pocket, numThreads = threads)),
        )
        reference = WaveReader.readWave(path(VOICE))
    }

    /**
     * Speaks [text] piece by piece; [onPiece] gets the sound as it is made and returns false to stop. Returns all of
     * the sound that was made.
     */
    @Synchronized
    fun speak(text: String, onPiece: (Speech) -> Boolean = { true }): Speech {
        check(!closed) { "This voice is closed." }
        val rate = engine.sampleRate()
        val config = GenerationConfig(
            referenceAudio = reference.samples,
            referenceSampleRate = reference.sampleRate,
            numSteps = steps,
        )
        val made = mutableListOf<FloatArray>()
        var wanted = true
        var waited = 0L
        val started = System.nanoTime()
        for (piece in pieces(text)) {
            val audio = engine.generateWithConfigAndCallback(piece, config) { samples ->
                val handed = System.nanoTime()
                wanted = wanted && onPiece(Speech(samples.copyOf(), rate))
                waited += System.nanoTime() - handed
                if (wanted) 1 else 0
            }
            made += audio.samples
            if (!wanted) break
        }
        val all = FloatArray(made.sumOf { it.size })
        // The time the caller spent with a piece is not the phone's pace.
        pace = pace(all.size, rate, System.nanoTime() - started - waited) ?: pace
        made.fold(0) { at, part -> part.copyInto(all, at); at + part.size }
        return Speech(all, rate)
    }

    @Synchronized
    override fun close() {
        if (closed) return
        closed = true
        engine.release()
    }

    companion object {
        /**
         * How finely each moment of sound is worked out. The engine's own default is 5; with 2 the first sound came
         * about three times sooner on an emulator and two transcribers still read the words back.
         */
        const val STEPS = 2

        /** The reference recording that gives the voice its sound. */
        const val VOICE = "alba.wav"

        /** Every file the voice needs, in one folder. Addresses, sizes and sums: the desktop's pocket-tts.json. */
        val FILES = listOf(
            "lm_flow.int8.onnx",
            "lm_main.int8.onnx",
            "encoder.onnx",
            "decoder.int8.onnx",
            "text_conditioner.onnx",
            "vocab.json",
            "token_scores.json",
            VOICE,
        )

        /** The files that are not there yet. */
        fun missing(folder: File): List<String> = FILES.filterNot { File(folder, it).isFile }
    }
}
