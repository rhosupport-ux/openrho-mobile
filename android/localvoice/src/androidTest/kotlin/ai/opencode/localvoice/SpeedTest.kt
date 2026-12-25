package ai.opencode.localvoice

import android.os.Build
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Measures a phone: how long the voice takes to load, then how long until the first sound and until all of it, for a
 * made-up sentence. Read the lines tagged LocalVoice. The files are in files/voice, or inside the test app.
 */
@RunWith(AndroidJUnit4::class)
class SpeedTest {
    @Test
    fun measures() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val folder = File(instrumentation.targetContext.filesDir, "voice").apply { mkdirs() }
        for (name in LocalVoice.missing(folder)) {
            instrumentation.context.assets.open(name).use { input ->
                File(folder, name).outputStream().use { input.copyTo(it) }
            }
        }
        val text = "The build passed this morning, and nothing else is waiting for you today."
        fun ms(from: Long, to: Long) = (to - from) / 1_000_000
        for ((steps, threads) in listOf(2 to 2, 2 to 4, 5 to 2)) {
            val opened = System.nanoTime()
            LocalVoice(folder, threads, steps).use { voice ->
                val loaded = System.nanoTime()
                repeat(2) { turn ->
                    val start = System.nanoTime()
                    var first = 0L
                    val speech = voice.speak(text) {
                        if (first == 0L) first = System.nanoTime()
                        true
                    }
                    Log.i(
                        "LocalVoice",
                        "speed ${Build.MANUFACTURER} ${Build.MODEL} steps=$steps threads=$threads turn=${turn + 1} " +
                            "load=${ms(opened, loaded)} first=${ms(start, first)} all=${ms(start, System.nanoTime())} " +
                            "sound=${speech.samples.size * 1000L / speech.sampleRate}",
                    )
                }
            }
        }
    }
}
