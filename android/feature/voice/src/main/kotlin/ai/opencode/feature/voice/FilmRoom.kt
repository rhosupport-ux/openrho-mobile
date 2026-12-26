// Film branch only, never merged: the emulator gives every app a silent microphone, so the words come from a file.
package ai.opencode.feature.voice

import io.livekit.android.audio.MixerAudioBufferCallback
import java.io.DataOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Each new file at the lab's input path (24 kHz, one channel, 16 bit) is said once, from its first sample. */
internal class FilmMicrophone : MixerAudioBufferCallback() {
    private val file = VoiceLabInput.path?.let(::File)
    private var seen = file?.lastModified() ?: 0L
    private var words = ByteArray(0)
    private var at = 0.0

    override fun onBufferRequest(originalBuffer: ByteBuffer, audioFormat: Int, channelCount: Int, sampleRate: Int, bytesRead: Int, captureTimeNs: Long): BufferResponse? {
        val changed = file?.lastModified() ?: return null
        if (changed != seen && changed != 0L) {
            seen = changed
            words = VoiceLabInput.samples()
            at = 0.0
        }
        val total = words.size / 2
        if (at >= total) return null
        val frames = bytesRead / 2 / channelCount
        val out = ByteBuffer.allocateDirect(bytesRead).order(ByteOrder.nativeOrder())
        val said = ShortArray(frames)
        for (frame in 0 until frames) {
            val i = at.toInt()
            val here = sample(i, total)
            said[frame] = (here + (sample(i + 1, total) - here) * (at - i)).toInt().toShort()
            repeat(channelCount) { out.putShort(said[frame]) }
            at += 24_000.0 / sampleRate
        }
        FilmTap.write("said", said, frames, sampleRate)
        return BufferResponse(out)
    }

    private fun sample(i: Int, total: Int): Int = if (i >= total) 0 else (words[i * 2].toInt() and 0xff) or (words[i * 2 + 1].toInt() shl 8)
}

/** What was said and what the speaker was given, each piece with its time: `milliseconds, rate, count, samples`. */
internal object FilmTap {
    private val files = mutableMapOf<String, DataOutputStream>()

    @Synchronized fun write(name: String, samples: ShortArray, count: Int, rate: Int) {
        val folder = VoiceLabInput.path?.let { File(it).parentFile } ?: return
        val out = files.getOrPut(name) { DataOutputStream(File(folder, "film-$name.bin").outputStream().buffered(1 shl 16)) }
        val bytes = ByteArray(count * 2)
        for (i in 0 until count) {
            bytes[i * 2] = samples[i].toByte()
            bytes[i * 2 + 1] = (samples[i].toInt() shr 8).toByte()
        }
        out.writeLong(System.currentTimeMillis())
        out.writeInt(rate)
        out.writeInt(count)
        out.write(bytes)
        out.flush()
    }
}

/** Film branch only, never merged: a stand-in's address in place of RHOBEAR's. */
object FilmApi {
    @Volatile var url: String? = null
}
