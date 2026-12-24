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
        class Read(val pieces: List<String>, val voice: String?, val speed: Float, val events: Channel<Event>)

        val reads = mutableListOf<Read>()
        var pauses = 0
        var resumes = 0
        var ended = 0
        var isSilenced = false
        val bar = mutableListOf<String>()

        val client = SpeechClient(
            read = { pieces, voice, speed ->
                val events = Channel<Event>(Channel.UNLIMITED)
                reads += Read(pieces, voice, speed, events)
                SpeechClient.Reading(
                    events = events.consumeAsFlow().onCompletion { ended += 1 },
                    pause = { pauses += 1 },
                    resume = {
                        resumes += 1
                        events.trySend(Event.Sounding)
                    },
                    move = { bar += "move $it" },
                    setSpeed = { bar += "speed $it" },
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

    /** Dictation or a talk holds a reading for good: nothing but a tap goes on, from the same place. */
    @Test fun aTalkPausesTheReadingAndOnlyATapGoesOn() = listen { voice, listen ->
        val owner = AudioSessionOwner(schedule = { _, _ -> })
        var soundStops = 0
        owner.onHolderActivating { soundStops += 1 }
        owner.onHolderActivating { listen.pause() }
        listen.tap("reply")
        voice.say(Event.Sounding)
        voice.say(Event.Reached(0.4f))
        runCurrent()

        val talk = owner.holder {}
        talk.activate {}
        assertEquals(ListenPlayback.Paused("reply"), listen.state.value)
        assertEquals("Sound effects still give way too", 1, soundStops)
        assertEquals(1, voice.pauses)
        talk.release()
        advanceTimeBy(ListenController.PATIENCE)
        assertEquals(ListenPlayback.Paused("reply"), listen.state.value)
        assertEquals(0.4f, listen.progress.value)
        assertEquals(0, voice.resumes)

        listen.tap("reply")
        runCurrent()
        assertEquals(ListenPlayback.Playing("reply"), listen.state.value)
        assertEquals(1, voice.reads.size)
    }

    /** Android took the sound first: the reading must not come back by itself when the talk was short. */
    @Test fun aReadingAndroidHoldsIsHeldForGood() = listen { voice, listen ->
        listen.tap("reply")
        voice.say(Event.Sounding)
        voice.say(Event.Paused)
        runCurrent()
        listen.pause()
        assertEquals(1, voice.pauses)
        assertEquals(ListenPlayback.Paused("reply"), listen.state.value)
    }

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

    @Test fun thePickedVoiceReadsAndASilentOneIsReplacedOnce() = runTest {
        val voice = Voice()
        var picked: String? = "mine"
        val listen = ListenController(voice.client, backgroundScope, picked = { picked })
        listen.tap("r1")
        advanceTimeBy(10_001)
        listen.tap("r1")
        picked = null
        listen.tap("r2")
        picked = "mine"
        listen.tap("r3")
        advanceTimeBy(10_001)
        listen.tap("r3")
        assertEquals(listOf("mine", null, null, null, "mine"), voice.reads.map { it.voice })
    }

    // region The play bar

    @Test fun theBarFollowsTheReadingAndReachesTheVoice() = listen { voice, listen ->
        listen.tap("r1")
        voice.say(Event.Sounding)
        voice.say(Event.Reached(0.4f))
        runCurrent()
        assertEquals(0.4f, listen.progress.value)
        listen.move(15)
        listen.setSpeed(1.5f)
        assertEquals(listOf("move 15", "speed 1.5"), voice.bar)
        advanceTimeBy(1_501)
        assertEquals("a voice that doesn't come back is noticed", ListenPlayback.Playing("r1", ListenNote.GettingReady), listen.state.value)
        voice.say(Event.Sounding)
        runCurrent()
        assertEquals(ListenPlayback.Playing("r1"), listen.state.value)
        listen.tap("r2")
        assertEquals("the next reply starts at its beginning", 0f, listen.progress.value)
    }

    @Test fun aSpeedIsKeptForTheNextReply() = runTest {
        val voice = Voice()
        var speed = 1f
        val listen = ListenController(voice.client, backgroundScope, speed = { speed })
        listen.tap("r1")
        speed = ListenPlace.faster(speed)
        listen.tap("r2")
        assertEquals(listOf(1f, 1.25f), voice.reads.map { it.speed })
        assertEquals(listOf(1.25f, 1.5f, 2f, 1f), ListenPlace.speeds.map(ListenPlace::faster))
    }

    @Test fun aJumpLandsOnAWordAndPastTheEndItIsOver() {
        // Ten sentences of 60 letters: 600 letters, 40 s at the usual 15 a second.
        val sentence = "a word ".repeat(9).take(60)
        val place = ListenPlace(List(10) { sentence })
        place.move(15, speed = 1f)
        assertEquals(3, place.piece)
        assertTrue("on the start of a word", place.letter == 0 || sentence[place.letter - 1] == ' ')
        assertEquals(0.37f, place.progress, 0.02f)
        place.move(-15, speed = 1f)
        assertEquals("back never goes before the start", 0f, place.progress, 0.02f)
        place.move(-15, speed = 1f)
        assertEquals(0f, place.progress)
        place.move(15, speed = 2f)
        assertEquals("twice as fast, 15 seconds are twice as many letters", 0.75f, place.progress, 0.02f)
        place.move(15, speed = 1f)
        assertTrue(place.isOver)
        assertEquals(1f, place.progress)
    }

    @Test fun aSlowVoiceJumpsFewerLetters() {
        val place = ListenPlace(List(10) { "x".repeat(60) })
        place.measure(0, from = 0, took = 12_000, speed = 1f)
        place.move(15, speed = 1f)
        assertEquals("five letters a second", 1, place.piece)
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
