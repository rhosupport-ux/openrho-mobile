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
 * Loading takes a moment and speaking takes longer, so neither belongs on the main thread. One caller at a time.
 */
class LocalVoice(private val folder: File, threads: Int = 2) : AutoCloseable {
    private val engine: OfflineTts
    private val reference: WaveData
    private var closed = false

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

    /** Speaks [text]; [onPiece] gets the sound as it is made and returns false to stop. */
    fun speak(text: String, onPiece: (Speech) -> Boolean = { true }): Speech {
        check(!closed) { "This voice is closed." }
        val rate = engine.sampleRate()
        val audio = engine.generateWithConfigAndCallback(
            text,
            GenerationConfig(referenceAudio = reference.samples, referenceSampleRate = reference.sampleRate),
        ) { samples -> if (onPiece(Speech(samples.copyOf(), rate))) 1 else 0 }
        return Speech(audio.samples, audio.sampleRate)
    }

    override fun close() {
        if (closed) return
        closed = true
        engine.release()
    }

    companion object {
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
