// OpenRho origin: new test file for OpenRho's universal Listen (spec §13).
package ai.opencode.feature.voice

import java.nio.file.Files
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SpeechCacheTests {
    private val settings = SpeechSettings(voiceID = "voice-1", engineID = "rhobear-omni")

    private fun cache(maxEntries: Int = 32): Pair<SpeechCache, java.io.File> {
        val directory = Files.createTempDirectory("speech-cache-tests-").toFile()
        return SpeechCache(directory, maxEntries) to directory
    }

    @Test fun aSavedClipLoads() {
        val (cache, _) = cache()
        val key = SpeechCacheKey.of("reply-1", listOf("Hello."), settings)
        val audio = SpeechAudio(byteArrayOf(1, 2, 3), "audio/mpeg")
        cache.save(key, audio)
        assertArrayEquals(byteArrayOf(1, 2, 3), cache.load(key))
    }

    @Test fun aChangedRevisionVoiceEngineOrSpeedMisses() {
        val (cache, _) = cache()
        val key = SpeechCacheKey.of("reply-1", listOf("Hello."), settings)
        cache.save(key, SpeechAudio(byteArrayOf(1), "audio/mpeg"))

        assertNull("Edited text", cache.load(SpeechCacheKey.of("reply-1", listOf("Hello!"), settings)))
        assertNull("Another voice", cache.load(SpeechCacheKey.of("reply-1", listOf("Hello."), settings.copy(voiceID = "voice-2"))))
        assertNull("Another engine", cache.load(SpeechCacheKey.of("reply-1", listOf("Hello."), settings.copy(engineID = "gpt-live"))))
        assertNull("Another speed", cache.load(SpeechCacheKey.of("reply-1", listOf("Hello."), settings.copy(speed = 1.5f))))
        assertNull("Another message", cache.load(SpeechCacheKey.of("reply-2", listOf("Hello."), settings)))
        assertArrayEquals("The original still hits", byteArrayOf(1), cache.load(key))
    }

    @Test fun pruningKeepsTheMostRecentlyHeard() {
        val (cache, _) = cache(maxEntries = 2)
        val first = SpeechCacheKey.of("reply-1", listOf("One."), settings)
        val second = SpeechCacheKey.of("reply-2", listOf("Two."), settings)
        val third = SpeechCacheKey.of("reply-3", listOf("Three."), settings)
        val audio = SpeechAudio(byteArrayOf(7), "audio/mpeg")
        cache.save(first, audio)
        Thread.sleep(5)
        cache.save(second, audio)
        Thread.sleep(5)
        // Hearing the first again makes it newer than the second.
        cache.load(first)
        cache.save(third, audio)

        assertArrayEquals("The replayed clip survives", byteArrayOf(7), cache.load(first))
        assertNull("The unheard oldest is evicted", cache.load(second))
        assertArrayEquals(byteArrayOf(7), cache.load(third))
    }

    @Test fun aLoadAfterSaveAcrossInstancesHits() {
        val (cache, directory) = cache()
        val key = SpeechCacheKey.of("reply-1", listOf("Persisted."), settings)
        cache.save(key, SpeechAudio(byteArrayOf(9), "audio/mpeg"))
        assertArrayEquals("Another app launch reads the same clip", byteArrayOf(9), SpeechCache(directory).load(key))
    }
}
