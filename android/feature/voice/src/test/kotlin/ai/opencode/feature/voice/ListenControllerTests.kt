// OpenRho origin: iOS `ListenControllerTests`.
package ai.opencode.feature.voice

import ai.opencode.feature.voice.SpeechClient.Event
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Listen: what becomes of the words, and a reading that is never silent without a word. */
class ListenControllerTests {
    /** A voice that says what the test tells it to. */
    private class Voice {
        class Read(val pieces: List<String>, val voice: String?, val events: Channel<Event>)

        val reads = mutableListOf<Read>()
        var pauses = 0
        var resumes = 0
        var ended = 0
        var isSilenced = false

        val client = SpeechClient(
            read = { pieces, voice ->
                val events = Channel<Event>(Channel.UNLIMITED)
                reads += Read(pieces, voice, events)
                SpeechClient.Reading(
                    events = events.consumeAsFlow().onCompletion { ended += 1 },
                    pause = { pauses += 1 },
                    resume = {
                        resumes += 1
                        events.trySend(Event.Sounding)
                    },
                )
            },
            another = { if (it == null) "spare" else null },
            isSilenced = { isSilenced },
        )

        fun say(event: Event) = reads.last().events.trySend(event)
        fun finish(error: Throwable? = null) = reads.last().events.close(error)
    }

    /** The controller's collectors live in the test's background scope, so a reading left open ends with the test. */
    private fun listen(body: TestScope.(Voice, ListenController) -> Unit) = runTest {
        val voice = Voice()
        body(voice, ListenController(voice.client, backgroundScope))
    }

    private fun ListenController.tap(replyID: String, text: String = "Hello there.") = toggle("screen", replyID, listOf(text))

    // region Spoken text

    @Test fun spokenTextStripsMarkdownAndCollapsesCode() {
        val spoken = ListenText.spoken(
            """
            ## Result

            The fix is in **VoiceRoute.kt**, see [the doc](https://example.com/voice).

            ```kotlin
            val neverRead = 1
            ```

            Ship `it` now.
            """.trimIndent(),
        )
        for (mark in listOf("#", "**", "`", "https://example.com", "neverRead")) assertFalse(mark, spoken.contains(mark))
        for (words in listOf("The fix is in VoiceRoute.kt", "the doc", "Ship it now.")) assertTrue(words, spoken.contains(words))
    }

    @Test fun addressesPathsAndTablesReadLikeWords() {
        for ((written, spoken) in listOf(
            "https://example.com/" to "example.com",
            "See https://www.example.com/what-is-this/?a=1. Then stop." to "See example.com. Then stop.",
            "(https://a.example/b), ok" to "(a.example), ok",
            """Open C:\Users\me\My Files\notes.md now.""" to "Open notes.md now.",
            "in /home/me/work/notes.md." to "in notes.md.",
            "edit src/app/main.kt on 12/22/2026" to "edit main.kt on 12/22/2026",
            "and/or 24/7" to "and/or 24/7",
            "| Day | Load |\n|---|:--:|\n| One | Light |" to "Day, Load\nOne, Light",
        )) assertEquals(spoken, ListenText.readable(written))
    }

    @Test fun aLongReplyIsReadSentenceBySentence() {
        val pieces = ListenText.pieces("How they talk\n\nShort. One thing at a time.\n—\n1. Reset now.")
        assertEquals(listOf("How they talk", "Short.", "One thing at a time."), pieces.take(3))
        assertFalse(pieces.contains("—"))
        assertTrue(ListenText.pieces("a".repeat(9_000)).all { it.length < 4_000 })
    }

    // endregion

    // region The reading

    @Test fun aTapReadsAndReturnsToIdle() = listen { voice, listen ->
        listen.tap("r1", "Hello there. How are you?")
        assertEquals(ListenPlayback.Loading("r1"), listen.state.value)
        assertEquals(listOf("Hello there.", "How are you?"), voice.reads.single().pieces)
        voice.say(Event.Sounding)
        runCurrent()
        assertEquals(ListenPlayback.Playing("r1"), listen.state.value)
        voice.finish()
        runCurrent()
        assertEquals(ListenPlayback.Idle, listen.state.value)
    }

    @Test fun aSecondTapPausesAndAThirdResumes() = listen { voice, listen ->
        listen.tap("r1")
        voice.say(Event.Sounding)
        runCurrent()
        listen.tap("r1")
        assertEquals(ListenPlayback.Paused("r1"), listen.state.value)
        advanceTimeBy(60_000)
        assertEquals("a pause is not silence", ListenPlayback.Paused("r1"), listen.state.value)
        listen.tap("r1")
        runCurrent()
        assertEquals(ListenPlayback.Playing("r1"), listen.state.value)
        assertEquals(1 to 1, voice.pauses to voice.resumes)
    }

    @Test fun androidPausingItShowsPlay() = listen { voice, listen ->
        listen.tap("r1")
        voice.say(Event.Sounding)
        voice.say(Event.Paused)
        runCurrent()
        assertEquals(ListenPlayback.Paused("r1"), listen.state.value)
    }

    @Test fun tappingWhileItPreparesStopsIt() = listen { voice, listen ->
        listen.tap("r1")
        listen.tap("r1")
        voice.say(Event.Sounding)
        runCurrent()
        assertEquals("a late sound never revives a stopped reading", ListenPlayback.Idle, listen.state.value)
        assertEquals(1, voice.ended)
    }

    @Test fun nothingToSayNeverStarts() = listen { voice, listen ->
        listen.tap("r1", "  \n—")
        assertEquals(ListenPlayback.Idle, listen.state.value)
        assertEquals(0, voice.reads.size)
    }

    @Test fun anotherReplyReplacesTheOnePlaying() = listen { voice, listen ->
        listen.tap("r1")
        voice.say(Event.Sounding)
        runCurrent()
        listen.tap("r2")
        voice.say(Event.Sounding)
        voice.reads[0].events.close()
        runCurrent()
        assertEquals("the first reply's end never stops the second", ListenPlayback.Playing("r2"), listen.state.value)
        assertEquals(1, voice.ended)
    }

    @Test fun onlyTheScreenThatIsReadingStopsIt() = listen { voice, listen ->
        listen.toggle("old", "r1", listOf("Hello."))
        listen.toggle("new", "r2", listOf("Hello."))
        listen.stop("old")
        assertEquals("r2", listen.state.value.replyID)
        listen.stop("new")
        runCurrent()
        assertEquals(ListenPlayback.Idle, listen.state.value)
        assertEquals(2, voice.ended)
    }

    // endregion

    // region Never silence without a word

    /** Words after a moment, the reason after ten seconds, and the next tap reads with another voice. */
    @Test fun aVoiceThatNeverAnswersIsReplaced() = listen { voice, listen ->
        listen.tap("r1")
        advanceTimeBy(1_501)
        assertEquals(ListenPlayback.Loading("r1", ListenNote.GettingReady), listen.state.value)
        advanceTimeBy(8_500)
        assertEquals(ListenPlayback.Failed("r1", ListenNote.NoSound), listen.state.value)
        runCurrent()
        assertEquals(1, voice.ended)

        listen.tap("r1")
        assertEquals(listOf(null, "spare"), voice.reads.map { it.voice })
        voice.say(Event.Sounding)
        runCurrent()
        assertEquals(ListenPlayback.Playing("r1"), listen.state.value)
        listen.tap("r2")
        assertEquals("the next reply too", "spare", voice.reads.last().voice)
    }

    @Test fun aVoiceThatStopsAnsweringMidwaySaysSo() = listen { voice, listen ->
        listen.tap("r1", "One. Two.")
        voice.say(Event.Sounding)
        runCurrent()
        advanceTimeBy(60_000)
        assertEquals("a long sentence is not silence", ListenPlayback.Playing("r1"), listen.state.value)
        voice.say(Event.Waiting)
        runCurrent()
        advanceTimeBy(1_501)
        assertEquals(ListenPlayback.Playing("r1", ListenNote.GettingReady), listen.state.value)
        advanceTimeBy(8_500)
        assertEquals(ListenPlayback.Failed("r1", ListenNote.NoSound), listen.state.value)
    }

    @Test fun aReadingThatEndsWithoutASoundIsAFailure() = listen { voice, listen ->
        listen.tap("r1")
        voice.finish()
        runCurrent()
        assertEquals(ListenPlayback.Failed("r1", ListenNote.NoSound), listen.state.value)
    }

    @Test fun aCallAndAPhoneWithoutAVoiceSaySo() = listen { voice, listen ->
        for (note in listOf(ListenNote.AudioBusy, ListenNote.NoVoice)) {
            listen.tap("r1")
            voice.finish(ListenError(note))
            runCurrent()
            assertEquals(ListenPlayback.Failed("r1", note), listen.state.value)
        }
        assertEquals("neither is the voice's fault", listOf(null, null), voice.reads.map { it.voice })
    }

    @Test fun aVolumeAtZeroIsSaid() = listen { voice, listen ->
        voice.isSilenced = true
        listen.tap("r1")
        voice.say(Event.Sounding)
        runCurrent()
        assertEquals(ListenPlayback.Playing("r1", ListenNote.VolumeDown), listen.state.value)
    }

    // endregion
}
