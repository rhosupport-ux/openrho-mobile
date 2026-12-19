// OpenRho origin: new file for OpenRho's universal Listen (spec §13).
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.dependencies.AppContext
import java.io.File
import java.security.MessageDigest

/** The voice/engine/shaping a reply was synthesized with; a change re-synthesizes. */
data class SpeechSettings(
    val voiceID: String?,
    val engineID: String,
    val speed: Float = 1.0f,
    val modelID: String? = null,
) {
    val tag: String get() = "$engineID/$modelID/$voiceID/$speed"
}

/**
 * §13 cache key: message ID, message revision (a content hash of the stored text),
 * voice ID, engine and speech settings. Replays of an unchanged message hit the cache.
 */
data class SpeechCacheKey(
    val messageID: String,
    val revision: String,
    val settings: SpeechSettings,
) {
    val fileName: String get() = "${sha256("$messageID|$revision|${settings.tag}")}.speech-audio"

    companion object {
        fun of(messageID: String, texts: List<String>, settings: SpeechSettings): SpeechCacheKey =
            SpeechCacheKey(messageID, revision = sha256(texts.joinToString("\n\n")), settings)

        internal fun sha256(text: String): String =
            MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }
    }
}

/**
 * On-disk Listen audio in `cacheDir/OpenCode/speech`, bounded by least-recently-read
 * eviction. Loads touch the file so a replayed clip survives longer than an unheard one.
 */
class SpeechCache(
    val directory: File = defaultDirectory(),
    private val maxEntries: Int = 32,
) {
    fun load(key: SpeechCacheKey): ByteArray? {
        val file = File(directory, key.fileName)
        if (!file.isFile) return null
        val data = try { file.readBytes() } catch (_: Exception) { return null }
        file.setLastModified(System.currentTimeMillis())
        return data
    }

    fun evict(key: SpeechCacheKey) {
        try { File(directory, key.fileName).delete() } catch (_: Exception) {}
    }

    fun save(key: SpeechCacheKey, audio: SpeechAudio) {
        try {
            directory.mkdirs()
            val file = File(directory, key.fileName)
            val staging = File(directory, "${key.fileName}.staging")
            staging.writeBytes(audio.bytes)
            if (!staging.renameTo(file)) {
                staging.delete()
                file.writeBytes(audio.bytes)
            }
            prune()
        } catch (_: Exception) {
            // A cache that can't write only means the next replay synthesizes again.
        }
    }

    private fun prune() {
        val files = directory.listFiles { f -> f.isFile && f.name.endsWith(".speech-audio") } ?: return
        if (files.size <= maxEntries) return
        files.sortedBy { it.lastModified() }.take(files.size - maxEntries).forEach { it.delete() }
    }

    companion object {
        /** `Caches/OpenCode/speech` (Android: `cacheDir/OpenCode/speech`). */
        fun defaultDirectory(): File = File(File(dependency(AppContext).cacheDir, "OpenCode"), "speech")
    }
}
