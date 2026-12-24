package ai.opencode.localvoice

import org.junit.Assert.assertEquals
import org.junit.Test

class PiecesTest {
    @Test
    fun oneShortSentenceStaysWhole() {
        assertEquals(listOf("I am on it."), pieces("I am on it."))
    }

    @Test
    fun sentencesAreSpokenOneByOne() {
        assertEquals(
            listOf("The build passed.", "Nothing else is open!", "Shall I send it?"),
            pieces("The build passed. Nothing else is open!  Shall I send it?"),
        )
    }

    @Test
    fun aLongFirstSentenceIsCutAtItsFirstPauseSoSoundStartsEarly() {
        assertEquals(
            listOf("The build passed this morning,", "and nothing else is waiting for you today.", "Then, later, we go on."),
            pieces("The build passed this morning, and nothing else is waiting for you today. Then, later, we go on."),
        )
    }

    @Test
    fun aPauseAfterAWordOrTwoIsNotWorthACut() {
        val text = "Yes, the build passed this morning and nothing else is waiting for you today."
        assertEquals(listOf(text), pieces(text))
    }

    @Test
    fun numbersAndEmptyTextAreLeftAlone() {
        assertEquals(listOf("It costs 1.5 cents for every 1,000 words you read."), pieces("It costs 1.5 cents for every 1,000 words you read."))
        assertEquals(emptyList<String>(), pieces("  \n "))
    }

    @Test
    fun paceIsSecondsOfSoundForEachSecondOfMakingIt() {
        assertEquals(2f, pace(samples = 48_000, rate = 24_000, nanos = 1_000_000_000)!!, 0.001f)
        assertEquals(0.5f, pace(samples = 24_000, rate = 24_000, nanos = 2_000_000_000)!!, 0.001f)
        assertEquals(null, pace(samples = 0, rate = 24_000, nanos = 5))
    }

    private class Loaded(private val closed: MutableList<Int>, val number: Int) : AutoCloseable {
        override fun close() {
            closed += number
        }
    }

    @Test
    fun theVoiceIsLoadedOnceWhileAnyoneHoldsItAndLetGoAfterTheLast() {
        var loads = 0
        val closed = mutableListOf<Int>()
        val kept = Kept { Loaded(closed, ++loads) }
        val reading = kept.open()
        val talk = kept.open()
        assertEquals(listOf(1, 1), listOf(reading.number, talk.number))
        kept.close()
        assertEquals(emptyList<Int>(), closed)
        kept.close()
        kept.close()
        assertEquals(listOf(1), closed)
        assertEquals(2, kept.open().number)
    }
}
