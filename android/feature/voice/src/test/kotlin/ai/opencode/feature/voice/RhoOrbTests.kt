package ai.opencode.feature.voice

import ai.opencode.core.testing.TestIsolationRule
import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import kotlin.math.hypot
import kotlin.math.sin

/**
 * The call's voice orb, Rho ([RhoOrbSim], [RhoOrbView]): state mapping, Thinking's tool
 * choreography, the house-token palettes, and the swimming lights' formations.
 */
class RhoOrbTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun config(
        mood: FloatingCallMood,
        speaking: Boolean = false,
        muted: Boolean = false,
        scene: FloatingCallScene? = null,
    ) = RhoOrbConfig(mood = mood, isMuted = muted, isSpeaking = speaking, scene = scene)

    @Test fun callMomentsMapToRhoStates() {
        assertEquals(RhoOrbState.connecting, config(FloatingCallMood.connecting).rhoState(userLevel = 0f))
        assertEquals(RhoOrbState.listening, config(FloatingCallMood.live).rhoState(userLevel = 0f))
        assertEquals(RhoOrbState.listening, config(FloatingCallMood.live).rhoState(userLevel = 0.5f))
        assertEquals(RhoOrbState.speaking, config(FloatingCallMood.live, speaking = true).rhoState(userLevel = 0f))
        assertEquals(RhoOrbState.bothSpeaking, config(FloatingCallMood.thinking, speaking = true).rhoState(userLevel = 0.5f))
        assertEquals(RhoOrbState.speaking, config(FloatingCallMood.live, speaking = true, muted = true).rhoState(userLevel = 0.5f))
        assertEquals(RhoOrbState.thinking, config(FloatingCallMood.thinking).rhoState(userLevel = 0f))
        assertEquals(RhoOrbState.confirming, config(FloatingCallMood.needsInput).rhoState(userLevel = 0f))
        assertEquals(RhoOrbState.sleeping, config(FloatingCallMood.ended).rhoState(userLevel = 0f))
        assertEquals(RhoOrbState.confirming, config(FloatingCallMood.live, scene = FloatingCallScene.needsInput).rhoState(userLevel = 0f))
        assertEquals(
            RhoOrbState.speaking,
            config(FloatingCallMood.live, muted = true, scene = FloatingCallScene.bothSpeaking).rhoState(userLevel = 0f),
        )
    }

    @Test fun toolNamesPickThinkingsChoreography() {
        assertEquals(RhoOrbChoreo.reasoning, RhoOrbChoreo.classify(null))
        assertEquals(RhoOrbChoreo.scan, RhoOrbChoreo.classify("read"))
        assertEquals(RhoOrbChoreo.scan, RhoOrbChoreo.classify("web_search"))
        assertEquals(RhoOrbChoreo.reasoning, RhoOrbChoreo.classify("mystery"))
        assertEquals(RhoOrbChoreo.scan, RhoOrbChoreo.classify("websearch"))
        assertEquals(RhoOrbChoreo.spark, RhoOrbChoreo.classify("bash"))
        assertEquals(RhoOrbChoreo.reasoning, RhoOrbChoreo.classify("task"))
    }

    @Test fun tunablesDefaultToRhosLook() {
        assertEquals(RhoOrbTuning(), RhoOrbTuning.current)
        assertEquals(87.0, RhoOrbTunables.size.defaultValue, 0.0)
        assertEquals("call.rhoOrb.size", RhoOrbTunables.size.key)
    }

    @Test fun palettesTargetTheHouseTokens() {
        assertEquals(Color(0xFF6D5BD0), RhoOrbPalette.listening.outer)
        assertEquals(Color(0xFF4C6ED9), RhoOrbPalette.thinking.outer)
        assertEquals(Color(0xFFE0A72E), RhoOrbPalette.confirming.outer)
        assertNotEquals(RhoOrbPalette.listening.outer, RhoOrbPalette.sleeping.outer)
        assertTrue("Connecting pulses faster than listening", RhoOrbPalette.connecting.pace > RhoOrbPalette.listening.pace)
        assertTrue("Sleeping is the dimmest", RhoOrbPalette.sleeping.glow < RhoOrbPalette.listening.glow)
    }

    @Test fun aVoiceStaysFinite() {
        val sim = RhoOrbSim()
        val tuning = RhoOrbTuning()
        var frame = sim.frame(tuning, RhoOrbPlacement(100f, 100f, 100f))
        for (i in 0 until 240) {
            val level = 0.4f + 0.3f * sin(i * 0.2f)
            sim.step(1f / 120, user = level, agent = 0f, next = RhoOrbState.listening, rm = false)
            frame = sim.frame(tuning, RhoOrbPlacement(100f, 100f, 100f))
        }
        assertEquals(100f, frame.radius)
        assertTrue(frame.energy > 0.05f)
        assertTrue(frame.glow.isFinite() && frame.glow > 0f)
        assertTrue(frame.squash.isFinite())
        assertTrue(frame.dilate in 0f..1f)
        assertTrue(frame.dots.all { it.isFinite() })
    }

    @Test fun reduceMotionHoldsStill() {
        val sim = RhoOrbSim()
        val tuning = RhoOrbTuning()
        sim.step(0f, user = 0f, agent = 0.5f, next = RhoOrbState.speaking, rm = true)
        val a = sim.frame(tuning, RhoOrbPlacement(0f, 0f, 100f))
        sim.step(0f, user = 0f, agent = 0.5f, next = RhoOrbState.speaking, rm = true)
        val b = sim.frame(tuning, RhoOrbPlacement(0f, 0f, 100f))
        assertEquals(a.clock, b.clock, 0f)
        assertEquals(a.levitation, b.levitation, 0f)
        assertEquals(a.glow, b.glow, 0f)
        assertEquals(a.dots.toList(), b.dots.toList())
    }

    /** Listening keeps the lights on the chamber ring; Thinking's spiral spreads them across it. */
    @Test fun theSwimmingLightsHoldTheirFormation() {
        val sim = RhoOrbSim()
        val tuning = RhoOrbTuning()
        repeat(120) { sim.step(1f / 120, user = 0.5f, agent = 0f, next = RhoOrbState.listening, rm = false) }
        val listening = sim.frame(tuning, RhoOrbPlacement(0f, 0f, 100f))
        val ringRadii = (0 until 24).map { hypot(listening.dots[it * 4], listening.dots[it * 4 + 1]) }
        assertTrue("Every light is on the chamber ring", ringRadii.all { it in 0.7f..0.95f })
        assertTrue("Alphas stay in range", (0 until 24).all { listening.dots[it * 4 + 3] in 0f..1f })

        repeat(120) { sim.step(1f / 120, user = 0f, agent = 0f, next = RhoOrbState.thinking, rm = false) }
        val thinking = sim.frame(tuning, RhoOrbPlacement(0f, 0f, 100f))
        val spiralRadii = (0 until 24).map { hypot(thinking.dots[it * 4], thinking.dots[it * 4 + 1]) }
        assertTrue("The spiral reaches in and out", spiralRadii.min() < 0.4f && spiralRadii.max() > 0.7f)

        repeat(60) { sim.step(1f / 120, user = 0f, agent = 0f, next = RhoOrbState.connecting, rm = false) }
        val connecting = sim.frame(tuning, RhoOrbPlacement(0f, 0f, 100f))
        val alphas = (0 until 24).map { connecting.dots[it * 4 + 3] }
        assertTrue("The chase has a bright head and a dim tail", alphas.max() > 0.9f && alphas.min() < 0.2f)
    }
}
