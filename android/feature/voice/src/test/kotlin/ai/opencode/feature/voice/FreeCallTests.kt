package ai.opencode.feature.voice

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DependencyValues
import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.server.OpenCodeLiveContentEvent
import android.media.AudioFormat
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** The call on this phone alone: what it says of a reply, and whose turn it is. */
class FreeCallTextTests {
    private fun next(text: String, from: Int, ended: Boolean) = FreeCallText.next(text, from, ended)

    @Test fun onlyWholeSentencesAreSaidWhileAReplyIsWritten() {
        val first = next("Sure. I’ll look at the fol", 0, false)
        assertEquals(listOf("Sure."), first.pieces)
        val second = next("Sure. I’ll look at the folder now.", first.offset, true)
        assertEquals(listOf("I’ll look at the folder now."), second.pieces)
        assertTrue(next("Sure. I’ll look at the folder now.", second.offset, true).pieces.isEmpty())
    }

    @Test fun aNumberOrAnAbbreviationEndsNothing() {
        assertTrue(next("It is version 1. ", 0, false).pieces.isEmpty())
        assertTrue(next("Use a list, e.g. this", 0, false).pieces.isEmpty())
        assertTrue(next("It costs 1.5 dollars", 0, false).pieces.isEmpty())
    }

    @Test fun codeAndTablesAreNamedNotRead() {
        val code = "Run this:\n```sh\nrm -rf build\n```\nThen try again."
        assertEquals(listOf("Run this:"), next(code.take(24), 0, false).pieces)
        assertEquals(listOf("Run this:", FreeCallText.code, "Then try again."), next(code, 0, true).pieces)
        val table = "Here:\n| a | b |\n|---|---|\n| 1 | 2 |\nThat is all."
        assertEquals(listOf("Here:", FreeCallText.table, "That is all."), next(table, 0, true).pieces)
    }

    @Test fun addressesAndMarksAreNotSpelled() {
        assertEquals(listOf("See example.com for notes."), FreeCallText.pieces("**See** https://www.example.com/a/b?c=1 for `notes`."))
    }

    @Test fun anEnginesSoundBecomesTheCalls() {
        val stereo = byteArrayOf(0, 64, 0, 64, 0, 64, 0, 64)
        assertEquals(4, callAudio(stereo, AudioFormat.ENCODING_PCM_16BIT, channels = 2, rate = 24_000).size)
        val halfRate = callAudio(ByteArray(2_400), AudioFormat.ENCODING_PCM_16BIT, channels = 1, rate = 12_000)
        assertEquals(4_800, halfRate.size)
        assertEquals(0, callAudio(ByteArray(8), AudioFormat.ENCODING_MP3, channels = 1, rate = 24_000).size)
    }
}

/** A call whose microphone, ears, voice and time the test holds. */
private class FreeCallBench(private val test: TestScope) {
    private val heard = Channel<FreeCallEars.Heard>(Channel.UNLIMITED)
    private val audioEvents = Channel<VoiceAudioEvent>(Channel.UNLIMITED)
    private val content = Channel<List<OpenCodeLiveContentEvent>>(Channel.UNLIMITED)
    val rendered = mutableListOf<String>()
    var flushes = 0
    val events = mutableListOf<VoiceCallEvent>()

    val call: FreeCallCoordinator = DependencyValues.withValues(
        DependencyValues.testing().update { this[Clock] = test.virtualClock() },
    ) {
        FreeCallCoordinator(
            ears = FreeCallEars(open = { FreeCallEars.Hearing(heard.consumeAsFlow(), {}, {}, {}) }, staysHere = { true }),
            mouth = FreeCallMouth(render = { text, _ -> rendered += text; ByteArray(PCM.chunkFrames * 2) { 1 } }),
            voice = { null },
            dispatcher = StandardTestDispatcher(test.testScheduler),
        )
    }

    suspend fun begin() {
        val audio = VoiceAudioClient(start = {
            VoiceAudioSession(emptyFlow(), audioEvents.consumeAsFlow(), { _, _ -> }, { flushes += 1; 50 }, {}, {})
        })
        val stream: Flow<VoiceCallEvent> = call.start(false, audio, content.consumeAsFlow())
        test.backgroundScope.launch { stream.collect { events += it } }
        settle()
    }

    fun settle() = test.testScheduler.runCurrent()

    fun say(text: String, final: Boolean = true) {
        heard.trySend(FreeCallEars.Heard(text, final))
        settle()
    }

    fun pause(milliseconds: Long = 1_300) {
        test.testScheduler.advanceTimeBy(milliseconds)
        settle()
    }

    fun write(vararg events: OpenCodeLiveContentEvent) {
        content.trySend(events.toList())
        settle()
    }

    fun drain() {
        audioEvents.trySend(VoiceAudioEvent.playbackDrained)
        settle()
    }

    val requests: List<String>
        get() = events.filterIsInstance<VoiceCallEvent.FunctionCall>().filter { it.name == "delegate" }
            .map { ((it.arguments as JsonObject)["text"] as JsonPrimitive).content }
}

class FreeCallCoordinatorTests {
    private fun call(body: suspend FreeCallBench.() -> Unit) = runTest {
        val bench = FreeCallBench(this)
        bench.begin()
        bench.body()
        bench.call.end()
    }

    private fun delta(text: String) = OpenCodeLiveContentEvent.TextDelta("m", 0, text)
    private fun ended(text: String, message: String = "m") = OpenCodeLiveContentEvent.TextEnded(message, 0, text)

    @Test fun aPauseEndsTheTurnAndTheReplyIsSaidAsItIsWritten() = call {
        assertEquals(listOf<VoiceCallEvent>(VoiceCallEvent.Connected), events)
        say("What is in", final = false)
        pause(700)
        assertTrue("Half a sentence is not a turn", requests.isEmpty())
        say("What is in my Downloads?")
        pause()
        assertEquals(listOf("What is in my Downloads?"), requests)

        write(delta("Mostly photos. And two"))
        assertEquals("The first sentence is said before the second is written", listOf("Mostly photos."), rendered)
        write(ended("Mostly photos. And two films."))
        call.completeFunction("free-1", "[COMPLETE] Mostly photos. And two films.")
        settle()
        assertEquals("Said once, not again when the work is done", listOf("Mostly photos.", "And two films."), rendered)
        drain()
        assertEquals(
            listOf(VoiceCallEvent.AssistantDone("free-reply-1", "Mostly photos. And two films."), VoiceCallEvent.AssistantPlaybackFinished),
            events.takeLast(2),
        )
    }

    @Test fun aReplyThatNeverStreamedIsSaidWhenTheWorkIsDone() = call {
        say("Hello")
        pause()
        call.completeFunction("free-1", "[COMPLETE] Hi there.")
        settle()
        assertEquals(listOf("Hi there."), rendered)
    }

    /** A stream that dropped and came back missed the first step; the finished reply fills that in and tells nothing again. */
    @Test fun aGapInTheStreamNeverBringsTheWholeStoryBack() = call {
        say("Sort my Downloads.")
        pause()
        write(ended("The films are moved.", message = "m2"))
        drain()
        call.completeFunction("free-1", "[COMPLETE] I found the folder.\n\nThe films are moved.")
        settle()
        assertEquals(listOf("The films are moved.", "I found the folder."), rendered)
    }

    @Test fun talkingOverItStopsItAndIsTheNextTurn() = call {
        say("Tell me about whales")
        pause()
        write(delta("Whales are large mammals. They"))
        say("Only the blue one please", final = false)
        assertEquals(1, flushes)
        write(ended("Whales are large mammals. They live in the sea."))
        assertEquals("The rest of what was cut off is not said", listOf("Whales are large mammals."), rendered)
        say("Only the blue one please")
        pause()
        assertEquals(listOf("Tell me about whales", "Only the blue one please"), requests)
    }

    @Test fun itsOwnVoiceInTheMicrophoneIsNobodysTurn() = call {
        say("Tell me about whales")
        pause()
        write(ended("Whales are large mammals."))
        say("whales are large")
        say("mhm")
        pause()
        assertEquals(0, flushes)
        assertEquals(1, requests.size)
    }

    @Test fun stopOnlySilences() = call {
        say("Tell me about whales")
        pause()
        write(delta("Whales are large mammals. "))
        say("Okay, stop.")
        pause()
        write(ended("More about whales.", message = "n"))
        assertEquals(listOf("Whales are large mammals."), rendered)
        assertEquals(1, requests.size)
    }

    @Test fun aLongJobGetsAShortLineNowAndThen() = call {
        say("Tidy the folder")
        pause()
        pause(3_000)
        assertTrue(rendered.isEmpty())
        pause(4_000)
        assertEquals(listOf("One moment, I’m on it."), rendered)
        drain()
        write(OpenCodeLiveContentEvent.ToolCalled("m", "t", OpenCodeJSONValue.Object(emptyMap())))
        pause(10_000)
        assertEquals("Not a running commentary", 1, rendered.size)
    }

    @Test fun aTapStopsIt() = call {
        call.hush()
        assertEquals("Nothing to stop", 0, flushes)
        say("Hello")
        pause()
        write(ended("Hello to you too."))
        call.hush()
        assertEquals(1, flushes)
    }

    @Test fun freeIsWhatEverybodyHasUntilAKeyIsThere() = DependencyValues.withValues(
        DependencyValues.testing().update { this[FreeTalkClient] = FreeTalkClient(isOffered = { true }) },
    ) {
        assertTrue(TalkWay.isFree(TalkWay.automatic, hasPhoneKey = false, voiceServer = VoiceServerChoice.Automatic))
        assertFalse(TalkWay.isFree(TalkWay.automatic, hasPhoneKey = true, voiceServer = VoiceServerChoice.Automatic))
        assertFalse(TalkWay.isFree(TalkWay.automatic, hasPhoneKey = false, voiceServer = VoiceServerChoice.Phone))
        assertTrue(TalkWay.isFree(TalkWay.free, hasPhoneKey = true, voiceServer = VoiceServerChoice.Phone))
        assertFalse(TalkWay.isFree(TalkWay.ownKey, hasPhoneKey = false, voiceServer = VoiceServerChoice.Automatic))
    }
}
