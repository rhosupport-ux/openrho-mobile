// OpenRho origin: new test file for OpenRho's universal Listen (spec §13).
package ai.opencode.feature.voice

import ai.opencode.server.OpenCodeServer
import java.nio.file.Files
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ListenControllerTests {
    private val server = OpenCodeServer(url = "http://127.0.0.1:4096", username = "opencode", password = "secret", name = "My Mac")
    private val settings = SpeechSettings(voiceID = "voice-1", engineID = "rhobear-omni")
    private val texts = listOf("First clause.", "Second clause.")

    private class FakePlayer : ListenPlayer {
        val events = mutableListOf<String>()
        val gates = mutableListOf<CompletableDeferred<Unit>>()

        /** While false, playback completes at once; while true, it holds until the test ends it. */
        var blocks = false
        var failures = 0
        var preparationGate: CompletableDeferred<Unit>? = null

        override suspend fun play(audio: SpeechAudio, onStarted: () -> Unit) {
            events += "play"
            if (failures > 0) {
                failures -= 1
                throw SpeechError.Failed(0)
            }
            preparationGate?.await()
            onStarted()
            if (!blocks) return
            val gate = CompletableDeferred<Unit>()
            gates += gate
            gate.await()
        }

        override fun pause() {
            events += "pause"
        }

        override fun resume() {
            events += "resume"
        }

        override fun stop() {
            events += "stop"
        }
    }

    private class Harness(
        support: suspend (OpenCodeServer) -> SpeechSupport = { SpeechSupport.supported },
        synthesize: suspend (OpenCodeServer, SpeechRequest) -> SpeechAudio = { _, _ -> SpeechAudio(byteArrayOf(1, 2, 3), "audio/mpeg") },
    ) {
        val supportCalls = mutableListOf<OpenCodeServer>()
        val synthesizeCalls = mutableListOf<SpeechRequest>()
        val speech = SpeechClient(
            support = { server -> supportCalls += server; support(server) },
            synthesize = { server, request -> synthesizeCalls += request; synthesize(server, request) },
        )
        val directory = Files.createTempDirectory("listen-tests-").toFile()
        val cache = SpeechCache(directory)
        val player = FakePlayer()
    }

    @Test fun tapLoadsPlaysAndCompletesToIdle() = runTest {
        val harness = Harness()
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()

        assertEquals(listOf(server), harness.supportCalls)
        assertEquals(1, harness.synthesizeCalls.size)
        assertEquals("First clause.\n\nSecond clause.", harness.synthesizeCalls[0].text)
        assertEquals("voice-1", harness.synthesizeCalls[0].voiceID)
        assertEquals("rhobear-omni", harness.synthesizeCalls[0].engineID)
        assertEquals(listOf("play"), harness.player.events)
        assertEquals(ListenPlayback.Idle, controller.state.value)
        // The synthesized clip is cached for the replay.
        val key = SpeechCacheKey.of("reply-1", texts, settings)
        assertTrue(harness.cache.load(key) != null)
    }

    @Test fun aReplayUsesTheCacheAndNeverRegenerates() = runTest {
        val harness = Harness()
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Idle, controller.state.value)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()

        assertEquals("A replay never synthesizes again", 1, harness.synthesizeCalls.size)
        assertEquals(listOf("play", "play"), harness.player.events)
        assertEquals(ListenPlayback.Idle, controller.state.value)
    }

    @Test fun pausingAndResumingTheSameReply() = runTest {
        val harness = Harness()
        harness.player.blocks = true
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Playing("reply-1"), controller.state.value)

        controller.toggle("reply-1", texts, server, settings)
        assertEquals(ListenPlayback.Paused("reply-1"), controller.state.value)
        assertEquals(listOf("play", "pause"), harness.player.events)

        controller.toggle("reply-1", texts, server, settings)
        assertEquals(ListenPlayback.Playing("reply-1"), controller.state.value)
        assertEquals(listOf("play", "pause", "resume"), harness.player.events)

        harness.player.gates[0].complete(Unit)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Idle, controller.state.value)
    }

    @Test fun switchingRepliesStopsThePreviousOne() = runTest {
        val harness = Harness()
        harness.player.blocks = true
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Playing("reply-1"), controller.state.value)

        controller.toggle("reply-2", listOf("Another reply."), server, settings)
        advanceUntilIdle()

        assertEquals(ListenPlayback.Playing("reply-2"), controller.state.value)
        assertEquals("Each reply synthesizes once", 2, harness.synthesizeCalls.size)
        assertEquals(listOf("play", "play"), harness.player.events)

        // The first reply's late completion can't move the state back.
        harness.player.gates[0].complete(Unit)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Playing("reply-2"), controller.state.value)

        harness.player.gates[1].complete(Unit)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Idle, controller.state.value)
    }

    @Test fun aServerWithoutTheRouteReadsUnavailable() = runTest {
        val harness = Harness(support = { SpeechSupport.unsupported })
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()

        assertEquals(ListenPlayback.Unavailable("reply-1"), controller.state.value)
        assertTrue("No synthesis without the route", harness.synthesizeCalls.isEmpty())
        assertTrue(harness.player.events.isEmpty())

        // A retry asks again and stays honest.
        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Unavailable("reply-1"), controller.state.value)
        assertEquals(2, harness.supportCalls.size)
        assertTrue(harness.synthesizeCalls.isEmpty())
    }

    @Test fun aFailedSynthesisReadsFailedAndRetriesOnTap() = runTest {
        val harness = Harness(synthesize = { _, _ -> throw SpeechError.Failed(500) })
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Failed("reply-1"), controller.state.value)
        assertTrue(harness.player.events.isEmpty())

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Failed("reply-1"), controller.state.value)
        assertEquals("A tap retries the synthesis", 2, harness.synthesizeCalls.size)
    }

    @Test fun tappingWhileSynthesizingPausesThenResumesTheSameRequest() = runTest {
        val gate = CompletableDeferred<Unit>()
        val harness = Harness(synthesize = { _, _ -> gate.await(); SpeechAudio(byteArrayOf(1), "audio/mpeg") })
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Loading("reply-1"), controller.state.value)

        controller.toggle("reply-1", texts, server, settings)
        assertEquals(ListenPlayback.Paused("reply-1"), controller.state.value)
        controller.toggle("reply-1", texts, server, settings)
        assertEquals(ListenPlayback.Loading("reply-1"), controller.state.value)
        assertEquals(1, harness.synthesizeCalls.size)

        gate.complete(Unit)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Idle, controller.state.value)
        assertEquals(listOf("play"), harness.player.events)
    }

    @Test fun pausingDuringPlayerPreparationPausesAtStartWithoutPlaying() = runTest {
        val harness = Harness()
        harness.player.blocks = true
        harness.player.preparationGate = CompletableDeferred()
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Loading("reply-1"), controller.state.value)
        controller.toggle("reply-1", texts, server, settings)
        assertEquals(ListenPlayback.Paused("reply-1"), controller.state.value)

        harness.player.preparationGate?.complete(Unit)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Paused("reply-1"), controller.state.value)
        assertEquals(listOf("play", "pause"), harness.player.events)

        harness.player.gates.single().complete(Unit)
        advanceUntilIdle()
    }

    @Test fun anEditedReplySynthesizesAnew() = runTest {
        val harness = Harness()
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Idle, controller.state.value)

        controller.toggle("reply-1", texts + "Edited clause.", server, settings)
        advanceUntilIdle()

        assertEquals("A changed revision is a new cache key", 2, harness.synthesizeCalls.size)
        assertEquals(ListenPlayback.Idle, controller.state.value)
    }

    @Test fun stopSilencesAndIdles() = runTest {
        val harness = Harness()
        harness.player.blocks = true
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Playing("reply-1"), controller.state.value)

        controller.stop()
        advanceUntilIdle()
        assertEquals(ListenPlayback.Idle, controller.state.value)
        assertEquals(listOf("play", "stop"), harness.player.events)
    }

    @Test fun anUnplayableClipIsEvictedAndRetrySynthesizesAgain() = runTest {
        val harness = Harness()
        harness.player.failures = 1
        val controller = ListenController(harness.speech, harness.cache, harness.player, this)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()
        assertEquals(ListenPlayback.Failed("reply-1"), controller.state.value)

        controller.toggle("reply-1", texts, server, settings)
        advanceUntilIdle()

        assertEquals("A bad cached clip never poisons retry", 2, harness.synthesizeCalls.size)
        assertEquals(listOf("play", "play"), harness.player.events)
        assertEquals(ListenPlayback.Idle, controller.state.value)
    }
}
