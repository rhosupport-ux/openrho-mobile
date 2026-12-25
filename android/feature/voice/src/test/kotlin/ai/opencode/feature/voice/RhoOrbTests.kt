package ai.opencode.feature.voice

import ai.opencode.core.testing.TestIsolationRule
import ai.rhobear.design.orb.RhoOrbWork
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/**
 * The call's orb ([RhoOrbView]): which call moment it shows and what our orb does for it. The drawing
 * itself is held to the web's numbers where it is made (rhobear-design, `parts/orb-at-work`).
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

    @Test fun ourOrbShowsWhatTheCallDoes() {
        fun work(mood: FloatingCallMood, speaking: Boolean = false, user: Float = 0f, tool: String? = null) =
            config(mood, speaking = speaking).copy(tool = tool).work(user)
        assertEquals(RhoOrbWork.Thinking, work(FloatingCallMood.connecting))
        assertEquals(RhoOrbWork.Listening, work(FloatingCallMood.live, user = 0.5f))
        assertEquals(RhoOrbWork.Speaking, work(FloatingCallMood.live, speaking = true))
        assertEquals("speaking over it", RhoOrbWork.Interrupted, work(FloatingCallMood.live, speaking = true, user = 0.5f))
        assertEquals(RhoOrbWork.Thinking, work(FloatingCallMood.thinking))
        assertEquals(RhoOrbWork.Searching, work(FloatingCallMood.thinking, tool = "web_search"))
        assertEquals(RhoOrbWork.Tool, work(FloatingCallMood.thinking, tool = "bash"))
        assertEquals(RhoOrbWork.Waiting, work(FloatingCallMood.needsInput))
    }

    @Test fun theOrbKeepsItsSize() {
        assertEquals(87.0, RhoOrbTunables.size.defaultValue, 0.0)
        assertEquals("call.rhoOrb.size", RhoOrbTunables.size.key)
    }
}
