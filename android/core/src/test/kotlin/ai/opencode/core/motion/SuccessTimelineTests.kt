package ai.opencode.core.motion

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SuccessTimelineTests {
    private val start = 100.0

    @Test
    fun theCircleMovesOnlyWithRealSteps() {
        val timeline = SuccessTimeline(start)
        timeline.step(0, 3, start)
        assertEquals("the tap is the first share", 0.25, timeline.frame(start + 1).circle, 1e-9)
        assertEquals("waiting adds nothing", 0.25, timeline.frame(start + 60).circle, 1e-9)
        timeline.step(1, 3, start + 60)
        assertEquals(0.25, timeline.frame(start + 60).circle, 1e-9)
        assertEquals(0.5, timeline.frame(start + 61).circle, 1e-9)
        timeline.step(0, 3, start + 62)
        assertEquals("never back", 0.5, timeline.frame(start + 63).circle, 1e-9)
        timeline.step(3, 3, start + 64)
        assertTrue("only a success closes it", timeline.frame(start + 90).circle < 1)
        assertNull(timeline.leavesAt)
        assertEquals(0.0, timeline.frame(start + 90).check, 0.0)
    }

    @Test
    fun aSuccessClosesDrawsTheCheckAndSettles() {
        val timeline = SuccessTimeline(start)
        timeline.step(0, 2, start)
        timeline.succeed(start + 5)
        assertEquals("the check waits for the circle", 0.0, timeline.frame(start + 5.2).check, 0.0)
        assertEquals(1.0, timeline.frame(start + 5.25).circle, 1e-9)
        assertEquals(1.0, timeline.frame(start + 5.5).check, 1e-9)
        assertTrue(timeline.frame(start + 5.64).scale > 1.05)
        assertEquals(1.0, timeline.frame(start + 6).scale, 1e-9)
        assertFalse(timeline.moves(start + 6))
        assertEquals(start + 5.25, timeline.checkedAt!!, 1e-9)
        assertEquals(start + 5 + 0.25 + 0.24 + 1.5, timeline.leavesAt!!, 1e-9)
    }

    @Test
    fun theMomentIsNeverShorterThanTwoAndAHalfSeconds() {
        val timeline = SuccessTimeline(start)
        timeline.succeed(start + 0.2)
        assertEquals(start + 2.5, timeline.leavesAt!!, 1e-9)
    }

    @Test
    fun aSuccessNobodySawWaitsForThem() {
        val timeline = SuccessTimeline(start)
        timeline.step(0, 2, start)
        timeline.hold(start + 1)
        assertEquals(0.92, timeline.frame(start + 500).circle, 1e-9)
        assertNull(timeline.leavesAt)
        timeline.succeed(start + 500)
        assertEquals("the whole moment then plays", start + 501.99, timeline.leavesAt!!, 1e-9)
    }

    @Test
    fun aFailureLeavesTheCircleOpenAndNothingChangesItAfter() {
        val timeline = SuccessTimeline(start)
        timeline.step(1, 3, start)
        timeline.fail(start + 3)
        timeline.succeed(start + 4)
        timeline.step(2, 3, start + 4)
        val frame = timeline.frame(start + 9)
        assertEquals(SuccessTimeline.Frame(0.5, 0.0, 1.0), frame)
        assertNull(timeline.leavesAt)
        assertNull(timeline.checkedAt)
    }

    @Test
    fun reducedMotionIsAStillPictureForTheSameTime() {
        val timeline = SuccessTimeline(start)
        timeline.step(0, 1, start)
        assertEquals(SuccessTimeline.Frame(0.5, 0.0, 1.0), timeline.frame(start, reduceMotion = true))
        timeline.succeed(start + 1)
        assertEquals(SuccessTimeline.Frame(1.0, 1.0, 1.0), timeline.frame(start + 1, reduceMotion = true))
        assertEquals(start + 2.99, timeline.leavesAt!!, 1e-9)
    }

    @Test
    fun theBigConfettiCrossesTheWindowAndIsGoneInTwoSeconds() {
        val confetti = Confetti.fall(colors = 5, seed = 7)
        assertEquals(70, confetti.pieces.size)
        assertEquals("every colour", (0..4).toSet(), confetti.pieces.map { it.color }.toSet())
        assertTrue("about 2 s, not ${confetti.lasts}", confetti.lasts in 1.8..2.1)
        for (piece in confetti.pieces) {
            assertNull(piece.place(0.0, 400.0, 800.0))
            assertNull(piece.place(confetti.lasts + 0.01, 400.0, 800.0))
            val places = (0..210).mapNotNull { piece.place(it / 100.0, 400.0, 800.0) }
            assertTrue("comes in at the top", places.first().y < 60)
            assertTrue("leaves at the bottom", places.last().y > 700)
            assertTrue(places.zipWithNext().all { (a, b) -> b.y > a.y })
        }
        assertNotNull((0..100).firstNotNullOfOrNull { confetti.pieces[it % 70].place(1.0, 400.0, 800.0) })
    }

    @Test
    fun theSmallConfettiComesOutOfTheCheckAndFades() {
        val confetti = Confetti.burst(colors = 5, seed = 7)
        for (piece in confetti.pieces) {
            val first = piece.place(0.0, 100.0, 100.0)!!
            assertEquals(50.0, first.x, 1e-9)
            assertEquals(50.0, first.y, 1e-9)
            val late = piece.place(confetti.lasts * 0.95, 100.0, 100.0)!!
            assertTrue(late.opacity < 0.2)
            assertTrue(maxOf(Math.abs(late.x - 50), Math.abs(late.y - 50)) > 15)
            assertNull(piece.place(confetti.lasts, 100.0, 100.0))
        }
    }
}
