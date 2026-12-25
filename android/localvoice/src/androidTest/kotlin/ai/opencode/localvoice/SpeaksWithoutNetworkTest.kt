package ai.opencode.localvoice

import android.net.ConnectivityManager
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs

/**
 * One sentence spoken from downloaded files with the network off. The files are put into the test app's files/voice
 * folder beforehand; the sound is left in files/spoken.wav to be listened to.
 */
@RunWith(AndroidJUnit4::class)
class SpeaksWithoutNetworkTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun speaksOneSentence() {
        assertNull("switch the network off first", context.getSystemService(ConnectivityManager::class.java).activeNetwork)
        val folder = File(context.filesDir, "voice")
        assertEquals(emptyList<String>(), LocalVoice.missing(folder))

        val started = System.nanoTime()
        LocalVoice(folder).use { voice ->
            val loaded = System.nanoTime()
            var first = 0L
            var pieces = 0
            val speech = voice.speak("This voice is speaking on your phone, with no network at all.") {
                if (pieces++ == 0) first = System.nanoTime()
                true
            }
            val done = System.nanoTime()
            fun ms(from: Long, to: Long) = (to - from) / 1_000_000
            Log.i(
                "LocalVoice",
                "load ${ms(started, loaded)} ms, first sound ${ms(loaded, first)} ms, all ${ms(loaded, done)} ms, " +
                    "${speech.samples.size * 1000L / speech.sampleRate} ms of sound, $pieces pieces",
            )
            assertTrue("sound as it is made", pieces > 1)
            assertTrue("more than a second", speech.samples.size > speech.sampleRate)
            assertTrue("not silence", speech.samples.maxOf { abs(it) } > 0.1f)
            write(File(context.filesDir, "spoken.wav"), speech)
        }
    }

    private fun write(file: File, speech: Speech) {
        val data = speech.samples.size * 2
        val wav = ByteBuffer.allocate(44 + data).order(ByteOrder.LITTLE_ENDIAN)
        wav.put("RIFF".toByteArray()).putInt(36 + data).put("WAVEfmt ".toByteArray()).putInt(16)
        wav.putShort(1).putShort(1).putInt(speech.sampleRate).putInt(speech.sampleRate * 2).putShort(2).putShort(16)
        wav.put("data".toByteArray()).putInt(data)
        speech.samples.forEach { wav.putShort((it.coerceIn(-1f, 1f) * 32767).toInt().toShort()) }
        file.writeBytes(wav.array())
    }
}
