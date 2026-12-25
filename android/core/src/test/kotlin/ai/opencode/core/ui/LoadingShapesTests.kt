package ai.opencode.core.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LoadingShapesTests {
    @Test
    fun theLightCrossesTheWholeBarInReadingDirection() {
        // Half a bar wide on each side of its middle: out of sight at both ends.
        assertEquals(-0.5f, LoadingShapes.lightCentre(0f, rightToLeft = false), 0f)
        assertEquals(1.5f, LoadingShapes.lightCentre(1f, rightToLeft = false), 0f)
        assertEquals(1.5f, LoadingShapes.lightCentre(0f, rightToLeft = true), 0f)
        assertEquals(-0.5f, LoadingShapes.lightCentre(1f, rightToLeft = true), 0f)
    }

    @Test
    fun aFastAnswerShowsNothingAndEveryBarFits() {
        assertEquals(250, LoadingShapes.waitMillis)
        assertTrue(LoadingShapes.lengths.all { it > 0f && it < 1f })
    }
}
