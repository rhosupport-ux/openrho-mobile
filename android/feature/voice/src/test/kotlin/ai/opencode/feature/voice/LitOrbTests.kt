// OpenRho origin: new file.
package ai.opencode.feature.voice

import ai.opencode.core.testing.TestIsolationRule
import ai.rhobear.design.orb.RhoOrbWork
import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** The light in the call's orb: it follows the voice and the moment, and muted is red. The same as LitOrbTests.swift. */
class LitOrbTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun LitOrbModel.run(seconds: Double, work: RhoOrbWork, muted: Boolean = false, level: Double = 0.0) = apply {
        repeat((seconds * 30).toInt()) { step(1 / 30.0, work, muted, level) }
    }

    private fun LitOrbModel.picture(): List<Double> = (-9..9).flatMap { y -> (-9..9).map { x -> x / 10.0 to y / 10.0 } }
        .filter { (x, y) -> x * x + y * y < 1 }.map { (x, y) -> brightness(x, y) }

    @Test fun theVoiceMakesMoreLight() {
        val quiet = LitOrbModel(RhoOrbWork.Speaking, muted = false)
        val loud = LitOrbModel(RhoOrbWork.Speaking, muted = false)
        // Over some seconds: one moment alone depends on where the light is.
        var less = 0.0
        var more = 0.0
        repeat(60) {
            less += quiet.run(.1, RhoOrbWork.Speaking, level = 0.0).picture().average()
            more += loud.run(.1, RhoOrbWork.Speaking, level = 1.0).picture().average()
        }
        assertTrue("$more should be well over $less", more > less * 1.2)
    }

    @Test fun mutedTurnsRedAndBack() {
        val orb = LitOrbModel(RhoOrbWork.Listening, muted = false)
        assertEquals(0.0, orb.red, 0.0)
        orb.run(1.0, RhoOrbWork.Listening, muted = true)
        assertTrue(orb.red > .99)
        val muted = LitOrbInk(Color(0xFFA9A3FF), orb.red).base
        assertTrue("red leads", muted.red > 3 * muted.green && muted.red > 3 * muted.blue)
        orb.run(1.0, RhoOrbWork.Listening)
        assertTrue(orb.red < .01)
    }

    @Test fun everyMomentIsLitAndMoves() {
        for (work in RhoOrbWork.entries) for (level in listOf(0.0, 1.0)) {
            val orb = LitOrbModel(work, muted = false).run(1.0, work, level = level)
            val before = orb.picture()
            assertTrue("$work", before.all { it in 0.0..1.0 } && before.max() > .3)
            assertNotEquals("$work", before, orb.run(.5, work, level = level).picture())
        }
    }

    @Test fun withoutAnimationsAMomentIsOnePicture() {
        val one = LitOrbModel(RhoOrbWork.Thinking, muted = false).apply { rest(RhoOrbWork.Thinking, muted = false) }
        val other = LitOrbModel(RhoOrbWork.Speaking, muted = true).run(3.0, RhoOrbWork.Speaking).apply { rest(RhoOrbWork.Thinking, muted = false) }
        assertEquals(one.picture(), other.picture())
    }
}
