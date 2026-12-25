// OpenRho Mobile — derived from anomalyco/opencode-mobile @ 350bbfe (MIT).
// Modified: the upstream Wisp/Living Orb artwork is gone; the call shows OpenRho's own
// orb with a light in it ([LitOrb]). See provenance/android.json.
package ai.opencode.feature.voice

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.tuning.Tunable
import ai.opencode.core.tuning.TuningStore
import ai.opencode.core.ui.OpenCodeTheme
import ai.rhobear.design.orb.RhoOrbAtWork
import ai.rhobear.design.orb.RhoOrbWork
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

/** The call moment the orb shows. */
enum class RhoOrbState { sleeping, connecting, listening, speaking, bothSpeaking, thinking, confirming }

/** Thinking's running-tool choreography. */
enum class RhoOrbChoreo {
    reasoning, scan, spark;

    companion object {
        private val scanWords = setOf(
            "read", "reading", "grep", "glob", "look", "looking", "search", "searching", "context", "find",
            "websearch", "webfetch", "fetch", "fetching", "inspect", "inspecting", "scan", "scanning",
            "check", "checking", "snapshot", "snapshotting", "list", "listing", "browse", "browsing",
            "doctor", "xray",
        )
        private val sparkWords = setOf(
            "edit", "editing", "write", "writing", "run", "running", "click", "clicking", "move", "moving",
            "bash", "shell", "computer", "act", "acting", "choose", "execute", "executing", "spotlight",
            "spotlighting", "guide", "guiding", "patch", "patching", "control", "controlling", "update",
            "updating", "type", "typing", "press", "pressing", "scroll", "scrolling", "drag", "dragging",
            "mac", "seer",
        )
        private val reasoningWords = setOf(
            "thinking", "think", "delegating", "delegate", "subagent", "researching", "research", "asking",
            "planning", "reasoning", "pondering", "task", "agent", "sessions", "say", "confirm",
        )

        /** The first keyword token in the tool name wins. */
        fun classify(tool: String?): RhoOrbChoreo {
            val raw = tool?.trim(' ', '\t')?.takeIf { it.isNotEmpty() } ?: return reasoning
            var word = StringBuilder()
            fun classify(token: String): RhoOrbChoreo? {
                if (token.isEmpty()) return null
                return when (token.lowercase()) {
                    in scanWords -> scan
                    in sparkWords -> spark
                    in reasoningWords -> reasoning
                    else -> null
                }
            }
            for (c in raw) {
                if (c.code < 128 && c.isLetterOrDigit()) {
                    word.append(c)
                } else {
                    classify(word.toString())?.let { return it }
                    word = StringBuilder()
                }
            }
            classify(word.toString())?.let { return it }
            return reasoning
        }
    }
}

/** What a Rho orb draws. */
data class RhoOrbConfig(
    val mood: FloatingCallMood,
    val isMuted: Boolean,
    val isSpeaking: Boolean,
    val scene: FloatingCallScene? = null,
    /** The tool the agent is running, which picks Thinking's choreography. */
    val tool: String? = null,
) {
    /** The orb's state for this call moment: speech first, then a request, work, and an open, listening call. */
    fun rhoState(userLevel: Float): RhoOrbState {
        if (scene != null) {
            return when (scene) {
                FloatingCallScene.idle, FloatingCallScene.listening -> RhoOrbState.listening
                FloatingCallScene.agentSpeaking -> RhoOrbState.speaking
                FloatingCallScene.bothSpeaking -> if (isMuted) RhoOrbState.speaking else RhoOrbState.bothSpeaking
                FloatingCallScene.thinking -> RhoOrbState.thinking
                FloatingCallScene.needsInput -> RhoOrbState.confirming
            }
        }
        if (mood == FloatingCallMood.connecting) return RhoOrbState.connecting
        if (mood == FloatingCallMood.ended) return RhoOrbState.sleeping
        val talking = !isMuted && userLevel > 0.06f
        if (isSpeaking) return if (talking) RhoOrbState.bothSpeaking else RhoOrbState.speaking
        if (mood == FloatingCallMood.needsInput) return RhoOrbState.confirming
        if (mood == FloatingCallMood.thinking) return RhoOrbState.thinking
        return RhoOrbState.listening
    }

    /** What our orb does for that moment. */
    fun work(userLevel: Float): RhoOrbWork = when (rhoState(userLevel)) {
        RhoOrbState.sleeping, RhoOrbState.listening -> RhoOrbWork.Listening
        RhoOrbState.connecting -> RhoOrbWork.Thinking
        RhoOrbState.speaking -> RhoOrbWork.Speaking
        RhoOrbState.bothSpeaking -> RhoOrbWork.Interrupted
        RhoOrbState.confirming -> RhoOrbWork.Waiting
        RhoOrbState.thinking -> when (RhoOrbChoreo.classify(tool)) {
            RhoOrbChoreo.scan -> RhoOrbWork.Searching
            RhoOrbChoreo.spark -> RhoOrbWork.Tool
            RhoOrbChoreo.reasoning -> RhoOrbWork.Thinking
        }
    }
}

/** Which of our two orbs a call shows. Agents at work always show the dotted one. */
internal enum class CallOrb {
    /** The dotted orb of agents at work ([RhoOrbAtWork]). */
    Dotted,

    /** A ball that fills its place, lit from inside ([LitOrb]). */
    Lit;

    companion object {
        /** The one switch: [Dotted] puts the call back to the orb it had. */
        val shown = Lit
    }
}

/** Where the orb sits in its view, in dp: it stays within [radius] of [center]. */
data class RhoOrbBloom(
    val center: Offset,
    val radius: Float,
    /** The orb fades out over [fade] dp above this line. */
    val bottom: Float = Float.MAX_VALUE,
    val fade: Float = 0.5f,
    /** Dots from side to side of the lit orb: few on the small one, so each can be seen. */
    val across: Int = 43,
)

object RhoOrbTunables {
    val size = Tunable("call.rhoOrb.size", "Orb Size", default = 87.0, range = 44.0..120.0, step = 1.0)

    fun register(store: TuningStore = TuningStore.shared) {
        store.register(size)
    }
}

/**
 * The call's orb, where [bloom] says. What it does follows the call; how strongly it moves follows the
 * voice that speaks. The call's words stand beside it, so it says nothing to a screen reader itself.
 *
 * @param isHidden faded out behind the panel: no drawing.
 */
@Composable
fun RhoOrbView(config: RhoOrbConfig, bloom: () -> RhoOrbBloom, modifier: Modifier = Modifier, isHidden: Boolean = false) {
    if (isHidden) return
    val now by rememberUpdatedState(config)
    val placed by rememberUpdatedState(bloom)
    val voices = VoiceAudioLevels.shared
    var work by remember { mutableStateOf(config.work(0f)) }
    LaunchedEffect(config) {
        while (true) {
            work = now.work(if (now.isMuted) 0f else voices.snapshot().user)
            if (now.scene != null) break
            delay(VOICE_CHECK_MS)
        }
    }
    // Interrupted is a moment: when both go on speaking, the orb listens to the person.
    var shown by remember { mutableStateOf(work) }
    LaunchedEffect(work) {
        shown = work
        if (work != RhoOrbWork.Interrupted) return@LaunchedEffect
        delay(INTERRUPTED_MS)
        shown = RhoOrbWork.Listening
    }
    val side by remember { derivedStateOf { (placed().radius * 2).roundToInt().coerceAtLeast(1) } }
    Box(
        modifier
            .clearAndSetSemantics {}
            .graphicsLayer { compositingStrategy = if (placed().bottom < size.height / density) CompositingStrategy.Offscreen else CompositingStrategy.Auto }
            .drawWithContent {
                drawContent()
                val at = placed()
                val bottom = at.bottom * density
                if (bottom < size.height) {
                    drawRect(Brush.verticalGradient(listOf(Color.Black, Color.Transparent), bottom - at.fade * density, bottom), blendMode = BlendMode.DstIn)
                }
            },
    ) {
        val still = rememberReduceMotion()
        if (CallOrb.shown == CallOrb.Lit) {
            LitOrb(
                shown,
                muted = config.isMuted,
                accent = OpenCodeTheme.colors.accent,
                placed = { placed() },
                still = still,
                level = {
                    val heard = voices.snapshot()
                    (if (now.scene != null) SCENE_LEVEL else if (now.isSpeaking) heard.assistant else if (now.isMuted) 0f else heard.user).toDouble()
                },
                modifier = Modifier.fillMaxSize(),
            )
            return@Box
        }
        RhoOrbAtWork(
            shown,
            ink = OpenCodeTheme.colors.text,
            ball = OpenCodeTheme.colors.accent,
            modifier = Modifier
                .offset {
                    val at = placed()
                    IntOffset(((at.center.x - side / 2f) * density).roundToInt(), ((at.center.y - side / 2f) * density).roundToInt())
                }
                .requiredSize(side.dp),
            size = side.dp,
            muted = config.isMuted,
            still = still || config.mood == FloatingCallMood.ended,
            level = if (config.scene != null) null else ({ voices.snapshot().let { if (now.isSpeaking) it.assistant else it.user }.toDouble() }),
        )
    }
}

/** A scripted scene has no voice: its light moves evenly. */
private const val SCENE_LEVEL = .3f
private const val VOICE_CHECK_MS = 80L
private const val INTERRUPTED_MS = 900L
