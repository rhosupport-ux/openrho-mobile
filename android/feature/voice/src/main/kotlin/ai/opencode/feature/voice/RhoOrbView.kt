// OpenRho Mobile — derived from anomalyco/opencode-mobile @ 350bbfe (MIT).
// Modified: replaced the upstream Wisp/Living Orb artwork with OpenRho's original Rho
// orb (layered glass membranes, a plasma iris and swimming chamber lights on the house
// tokens). See provenance/android.json.
package ai.opencode.feature.voice

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.tuning.AnimationTimeScale
import ai.opencode.core.tuning.Tunable
import ai.opencode.core.tuning.TuningStore
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.IntSize
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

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
    /** Where the body sits when the view is bigger than it (One Shape's card and sheet). Null centres it in the view. */
    val bloom: RhoOrbBloom? = null,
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
}

/** The body inside a bigger field, in the view's dp. */
data class RhoOrbBloom(
    val center: Offset,
    val radius: Float,
    /** The orb fades out over [fade] dp above this line. */
    val bottom: Float = Float.MAX_VALUE,
    val fade: Float = 0.5f,
    /** The glass the body sits in, which it feathers into (the card or sheet). */
    val visible: Rect? = null,
) {
    /** What the placed orb feathers into: the visible shape (or the body), its corner, and how far in it fades. */
    data class Edge(val shape: Rect, val corner: Float, val feather: Float)

    fun edge(feather: Double): Edge {
        val shape = visible ?: Rect(center.x - radius, center.y - radius, center.x + radius, center.y + radius)
        val half = min(shape.width, shape.height) / 2
        val corner = FloatingCallStageTunables.cardRadius.value.toFloat()
        return Edge(shape, if (visible == null) radius else min(corner, half), min(feather.toFloat(), 0.18f * half))
    }
}

/** The mood's palette: iris core, iris edge, plasma gas, light colour, and how hot and fast it runs. */
data class RhoOrbPalette(
    val inner: Color,
    val outer: Color,
    val gas: Color,
    val spark: Color,
    val glow: Float,
    val pace: Float,
    val heat: Float,
) {
    fun blend(toward: RhoOrbPalette, k: Float): RhoOrbPalette = RhoOrbPalette(
        inner = lerp(inner, toward.inner, k),
        outer = lerp(outer, toward.outer, k),
        gas = lerp(gas, toward.gas, k),
        spark = lerp(spark, toward.spark, k),
        glow = glow + (toward.glow - glow) * k,
        pace = pace + (toward.pace - pace) * k,
        heat = heat + (toward.heat - heat) * k,
    )

    companion object {
        val listening = RhoOrbPalette(Color(0xFFCFC6FF), Color(0xFF6D5BD0), Color(0xFF8F7BFF), Color(0xFFEFE9FF), 0.50f, 0.55f, 0.35f)
        val speaking = RhoOrbPalette(Color(0xFFDDD5FF), Color(0xFF7C63E8), Color(0xFF9D8AFF), Color(0xFFFFFFFF), 0.62f, 0.80f, 0.55f)
        val bothSpeaking = RhoOrbPalette(Color(0xFFEAE4FF), Color(0xFF7C63E8), Color(0xFFA794FF), Color(0xFFFFFFFF), 0.70f, 1.05f, 0.70f)
        val thinking = RhoOrbPalette(Color(0xFFB9CCFF), Color(0xFF4C6ED9), Color(0xFF7C96EE), Color(0xFFDCE7FF), 0.45f, 0.70f, 0.40f)
        val confirming = RhoOrbPalette(Color(0xFFFFE3A3), Color(0xFFE0A72E), Color(0xFFF5C55C), Color(0xFFFFF6E0), 0.55f, 0.50f, 0.50f)
        val connecting = RhoOrbPalette(Color(0xFF9C94D8), Color(0xFF56509A), Color(0xFF6E68B8), Color(0xFFC9C4F2), 0.38f, 1.25f, 0.25f)
        val sleeping = RhoOrbPalette(Color(0xFF79808F), Color(0xFF3E4557), Color(0xFF525A6E), Color(0xFFAEB6C6), 0.22f, 0.35f, 0.12f)

        fun target(state: RhoOrbState): RhoOrbPalette = when (state) {
            RhoOrbState.sleeping -> sleeping
            RhoOrbState.connecting -> connecting
            RhoOrbState.listening -> listening
            RhoOrbState.speaking -> speaking
            RhoOrbState.bothSpeaking -> bothSpeaking
            RhoOrbState.thinking -> thinking
            RhoOrbState.confirming -> confirming
        }
    }
}

/** The orb's look, tunable from the devtools panel. */
object RhoOrbTunables {
    val size = Tunable("call.rhoOrb.size", "Orb Size", default = 87.0, range = 44.0..120.0, step = 1.0)
    val glow = Tunable("call.rhoOrb.glow", "Glow", default = 0.5, range = 0.0..1.2, step = 0.02)
    val pace = Tunable("call.rhoOrb.pace", "Pace", default = 1.0, range = 0.4..2.0, step = 0.05)

    fun register(store: TuningStore = TuningStore.shared) {
        store.register(size)
        store.register(glow, pace)
    }
}

/** The tunables read once per frame, clamped to their ranges. */
data class RhoOrbTuning(
    val size: Float = 87f,
    val glow: Float = 0.5f,
    val pace: Float = 1f,
) {
    fun clamped(): RhoOrbTuning {
        fun c(v: Float, lo: Float, hi: Float, fallback: Float) = if (v.isFinite()) min(max(v, lo), hi) else fallback
        return copy(size = c(size, 44f, 120f, 87f), glow = c(glow, 0f, 1.2f, 0.5f), pace = c(pace, 0.4f, 2f, 1f))
    }

    companion object {
        val current: RhoOrbTuning
            get() {
                val t = RhoOrbTunables
                return RhoOrbTuning(size = t.size.value.toFloat(), glow = t.glow.value.toFloat(), pace = t.pace.value.toFloat()).clamped()
            }
    }
}

/** Where the body is drawn: centre and radius in pixels. */
data class RhoOrbPlacement(val centerX: Float, val centerY: Float, val radius: Float)

/** One frame of the orb, ready to draw: body, iris and lights in unit-orb space. */
class RhoOrbFrame(
    val centerX: Float,
    val centerY: Float,
    val radius: Float,
    /** The levitation offset, in body radii. */
    val levitation: Float,
    /** The soft-body squash, in body radii of stretch. */
    val squash: Float,
    val palette: RhoOrbPalette,
    /** The iris glow strength, throb included. */
    val glow: Float,
    /** The voice energy driving the iris and the lights. */
    val energy: Float,
    /** The pupil's dilation, 0.4 closed to 1 open. */
    val dilate: Float,
    /** The swimming lights: x, y, size and alpha per light, in body radii. */
    val dots: FloatArray,
    /** The iris clock, for the rings and sweeps that keep their own phase. */
    val clock: Float,
)

private class RhoSpring(private val k: Float, private val c: Float) {
    var x = 0f
    var v = 0f

    fun step(dt: Float, target: Float = 0f, force: Float = 0f): Float {
        val a = -k * (x - target) - c * v + force
        v += a * dt
        x += v * dt
        return x
    }
}

/** Rho's levitation: a rounded |sin| whose dips turn around quicker than its top lingers. */
internal fun rhoLevitate(phase: Float): Float {
    val u = sin(phase)
    val b = (sqrt(u * u + 0.06f) - 0.245f) / 0.785f
    val amp = 0.075f * (1f + 0.3f * sin(phase * 0.23f + 1f))
    return amp * (b - 0.5f) + 0.02f * sin(phase * 0.11f + 2f)
}

private const val RHO_LEV_RATE = PI.toFloat() / 2.3f
private const val RHO_DOT_COUNT = 24

private enum class RhoOrbFormation { swim, spiral, sweep, burst, ringPulse, chase }

/**
 * Rho's body and lights, stepped at display rate. The palette blends toward the state's mood, the
 * body levitates and squashes on damped springs, and the chamber lights hold the state's
 * formation: swimming trains, Thinking's spiral/sweep/burst, Confirming's ring pulse,
 * Connecting's chase.
 */
class RhoOrbSim {
    var state = RhoOrbState.sleeping
        private set

    private var palette = RhoOrbPalette.target(RhoOrbState.sleeping)
    private var lev = 0f
    private var clock = 0f
    private var energy = 0f
    private var dilate = 0.4f
    private val squash = RhoSpring(60f, 7f)
    private val pull = RhoSpring(38f, 3.2f)
    private var tool: String? = null
    private var choreo = RhoOrbChoreo.reasoning
    private val dots = FloatArray(RHO_DOT_COUNT * 4)

    fun setWorkingTool(tool: String?) {
        if (this.tool == tool) return
        this.tool = tool
        choreo = RhoOrbChoreo.classify(tool)
    }

    fun step(dt: Float, user: Float, agent: Float, next: RhoOrbState, rm: Boolean) {
        state = next
        val energyGoal = when (next) {
            RhoOrbState.speaking, RhoOrbState.bothSpeaking -> agent
            RhoOrbState.listening -> user * 0.6f
            else -> 0f
        }
        if (rm) {
            palette = RhoOrbPalette.target(next)
            energy = energyGoal
            dilate = if (next == RhoOrbState.listening) 0.7f else 0.4f
            return
        }
        clock += dt
        val k = 1f - exp(-dt * 3.2f)
        palette = palette.blend(RhoOrbPalette.target(next), k)
        energy += (energyGoal - energy) * (1f - exp(-dt * 8f))
        lev += dt * RHO_LEV_RATE
        val h = 0.01f
        val liftAcc = (rhoLevitate(lev + h) - 2f * rhoLevitate(lev) + rhoLevitate(lev - h)) / (h * h) * RHO_LEV_RATE * RHO_LEV_RATE
        pull.step(dt, min(0.07f, max(-0.02f, liftAcc * 0.05f)))
        val speech = if (next == RhoOrbState.speaking || next == RhoOrbState.bothSpeaking) energy * 0.012f else 0f
        squash.step(dt, min(0.08f, max(-0.08f, pull.x)) + speech)
        val dilateGoal = if (next == RhoOrbState.listening) 0.7f else 0.4f
        dilate += (dilateGoal - dilate) * k
    }

    private fun formation(): RhoOrbFormation = when (state) {
        RhoOrbState.sleeping -> RhoOrbFormation.swim
        RhoOrbState.connecting -> RhoOrbFormation.chase
        RhoOrbState.listening, RhoOrbState.speaking, RhoOrbState.bothSpeaking -> RhoOrbFormation.swim
        RhoOrbState.thinking -> when (choreo) {
            RhoOrbChoreo.reasoning -> RhoOrbFormation.spiral
            RhoOrbChoreo.scan -> RhoOrbFormation.sweep
            RhoOrbChoreo.spark -> RhoOrbFormation.burst
        }
        RhoOrbState.confirming -> RhoOrbFormation.ringPulse
    }

    /** The lights' places for this frame: x, y, size (1 is the head size) and alpha, in body radii. */
    private fun swim(pace: Float, sleeping: Boolean) {
        for (i in 0 until RHO_DOT_COUNT) {
            val k = i / 4
            val j = i % 4
            val direction = if (k % 2 == 0) 1f else -1f
            val angle = k * 1.7f + j * 0.55f + clock * (0.55f + 0.08f * k) * 0.45f * pace * direction
            val wobble = if (sleeping) 0f else 0.04f * sin(k * 2.1f + clock * 0.5f)
            val r = 0.85f * (1f + wobble)
            dots[i * 4] = cos(angle) * r
            dots[i * 4 + 1] = sin(angle) * r
            dots[i * 4 + 2] = 1f
            dots[i * 4 + 3] = if (sleeping) 0.32f else 0.9f
        }
    }

    private fun spiral(pace: Float) {
        val flow = clock * 0.0144f * RHO_DOT_COUNT * pace
        for (i in 0 until RHO_DOT_COUNT) {
            val s = (i + flow) % RHO_DOT_COUNT
            val u = s / RHO_DOT_COUNT
            val angle = u * PI.toFloat() * 4.2f + clock * 0.6f * pace
            val r = 0.12f + 0.68f * u
            dots[i * 4] = cos(angle) * r
            dots[i * 4 + 1] = sin(angle) * r
            dots[i * 4 + 2] = 0.9f
            dots[i * 4 + 3] = 0.85f
        }
    }

    private fun sweep(pace: Float) {
        for (i in 0 until RHO_DOT_COUNT) {
            val angle = clock * 1.7f * pace + i * 0.09f
            dots[i * 4] = cos(angle) * 0.85f
            dots[i * 4 + 1] = sin(angle) * 0.85f
            dots[i * 4 + 2] = 1f
            dots[i * 4 + 3] = 0.95f
        }
    }

    private fun burst(pace: Float) {
        for (i in 0 until RHO_DOT_COUNT) {
            val phase = clock * 3f * pace + i * 0.7f
            val r = 0.85f * (0.72f + 0.28f * abs(sin(phase)))
            val angle = i * (2f * PI.toFloat() / RHO_DOT_COUNT) + clock * 0.4f * pace
            dots[i * 4] = cos(angle) * r
            dots[i * 4 + 1] = sin(angle) * r
            dots[i * 4 + 2] = 0.9f + 0.3f * abs(sin(phase))
            dots[i * 4 + 3] = 0.55f + 0.4f * abs(sin(phase))
        }
    }

    private fun ringPulse(pace: Float) {
        val pulse = sin(clock * 4f * pace)
        for (i in 0 until RHO_DOT_COUNT) {
            val angle = i * (2f * PI.toFloat() / RHO_DOT_COUNT) + clock * 0.3f * pace
            val r = 0.85f * (1f + 0.05f * pulse)
            dots[i * 4] = cos(angle) * r
            dots[i * 4 + 1] = sin(angle) * r
            dots[i * 4 + 2] = 1f
            dots[i * 4 + 3] = 0.6f + 0.3f * pulse
        }
    }

    private fun chase(pace: Float) {
        val head = clock * 2.4f * pace
        for (i in 0 until RHO_DOT_COUNT) {
            val angle = i * (2f * PI.toFloat() / RHO_DOT_COUNT)
            val behind = ((head - angle) % (2f * PI.toFloat()) + 2f * PI.toFloat()) % (2f * PI.toFloat()) / (2f * PI.toFloat())
            dots[i * 4] = cos(angle) * 0.85f
            dots[i * 4 + 1] = sin(angle) * 0.85f
            dots[i * 4 + 2] = 0.7f + 0.5f * (1f - behind)
            dots[i * 4 + 3] = 0.12f + 0.83f * (1f - behind) * (1f - behind)
        }
    }

    /** Steps into a drawable frame. [tuning] scales the glow and pace; [placement] is the body in pixels. */
    fun frame(tuning: RhoOrbTuning, placement: RhoOrbPlacement): RhoOrbFrame {
        val pace = palette.pace * tuning.pace * when (state) {
            RhoOrbState.speaking, RhoOrbState.bothSpeaking -> 1f + energy * 0.8f
            else -> 1f
        }
        when (formation()) {
            RhoOrbFormation.swim -> swim(pace, sleeping = state == RhoOrbState.sleeping)
            RhoOrbFormation.spiral -> spiral(pace)
            RhoOrbFormation.sweep -> sweep(pace)
            RhoOrbFormation.burst -> burst(pace)
            RhoOrbFormation.ringPulse -> ringPulse(pace)
            RhoOrbFormation.chase -> chase(pace)
        }
        val throb = 1f + (1f - palette.heat) * 0.1f * sin(clock * 1.3f) + palette.heat * palette.heat * 0.14f * sin(clock * 2.4f)
        val glow = palette.glow * (0.55f + palette.heat) * (1f + energy * 0.35f) * throb * (tuning.glow / 0.5f)
        return RhoOrbFrame(
            centerX = placement.centerX,
            centerY = placement.centerY,
            radius = placement.radius,
            levitation = rhoLevitate(lev),
            squash = squash.x,
            palette = palette,
            glow = glow,
            energy = energy,
            dilate = dilate,
            dots = dots,
            clock = clock,
        )
    }
}

/**
 * Steps [RhoOrbSim] at display rate and holds the latest [RhoOrbFrame]. A plain object, one per
 * mounted orb; main thread only.
 */
class RhoOrbRenderer private constructor() {
    private val sim = RhoOrbSim()
    private var last: Double? = null
    private var tool: String? = null

    private val levels = VoiceAudioLevels.shared

    var config = RhoOrbConfig(mood = FloatingCallMood.live, isMuted = false, isSpeaking = false)
    var tuning = RhoOrbTuning()
    var isStill = false

    /** The newest frame, once one has been rendered. */
    var frame: RhoOrbFrame? = null
        private set

    fun resetClock() {
        last = null
    }

    /** Steps (or stills) the orb for the frame at [nowSeconds]; null when there's nothing to draw into. */
    fun render(nowSeconds: Double, pixelWidth: Int, pixelHeight: Int, scale: Float): RhoOrbFrame? {
        if (pixelWidth < 1 || pixelHeight < 1 || scale <= 0f) return null
        val dt = AnimationTimeScale.shared.scaledDelta(max(0.0, min(0.05, nowSeconds - (last ?: nowSeconds))))
        last = if (isStill) null else nowSeconds
        val (user, agent) = voice(nowSeconds)
        if (config.tool != tool) {
            tool = config.tool
            sim.setWorkingTool(tool)
        }
        sim.step(dt.toFloat(), user, agent, config.rhoState(user), isStill)
        val frame = sim.frame(tuning, placement(pixelWidth, pixelHeight, scale))
        this.frame = frame
        return frame
    }

    private fun placement(width: Int, height: Int, scale: Float): RhoOrbPlacement {
        config.bloom?.let { bloom ->
            return RhoOrbPlacement(bloom.center.x * scale, bloom.center.y * scale, max(bloom.radius * scale, 1f))
        }
        val radius = max(min(width, height) / 2f * 0.86f, 1f)
        return RhoOrbPlacement(width / 2f, height / 2f, radius)
    }

    private fun voice(time: Double): Pair<Float, Float> {
        val scene = config.scene
        var levels: Pair<Float, Float> = if (scene != null) {
            val virtual = AnimationTimeScale.shared.now(time)
            val you = RhoOrbVoiceSignal.sample(virtual, seed = 0.4).level.toFloat()
            val agent = RhoOrbVoiceSignal.sample(virtual, seed = 1.9).level.toFloat()
            when (scene) {
                FloatingCallScene.listening -> you to 0f
                FloatingCallScene.agentSpeaking -> 0f to agent
                FloatingCallScene.bothSpeaking -> you to agent
                FloatingCallScene.idle, FloatingCallScene.thinking, FloatingCallScene.needsInput -> 0f to 0f
            }
        } else {
            val live = levels.snapshot()
            live.user to live.assistant
        }
        if (config.isMuted) levels = 0f to levels.second
        return levels
    }

    companion object {
        fun make(): RhoOrbRenderer? = runCatching { RhoOrbRenderer() }.getOrNull()
    }
}

/**
 * The call's voice orb: Rho's glass membranes, plasma iris and swimming chamber lights.
 *
 * A Compose [Canvas] whose `withFrameNanos` loop steps the plain-object [RhoOrbRenderer] only
 * while it shows. Under Reduce Motion it draws once whenever its inputs change.
 *
 * @param isHidden faded out behind the panel: no drawing.
 * @param bloom where the bloom is this frame, read as each frame renders (overrides `config.bloom`).
 */
@Composable
fun RhoOrbView(config: RhoOrbConfig, modifier: Modifier = Modifier, isHidden: Boolean = false, bloom: (() -> RhoOrbBloom?)? = null) {
    LaunchedEffect(Unit) { RhoOrbTunables.register() }
    val reduceMotion = rememberReduceMotion()
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val renderer = remember { RhoOrbRenderer.make() } ?: return
    val density = LocalDensity.current.density
    var size by remember { mutableStateOf(IntSize.Zero) }
    var frame by remember { mutableIntStateOf(0) }
    val currentConfig by rememberUpdatedState(config)
    val currentBloom by rememberUpdatedState(bloom)

    fun configure() {
        val bloomNow = currentBloom
        renderer.config = if (bloomNow != null) currentConfig.copy(bloom = bloomNow()) else currentConfig
        renderer.tuning = RhoOrbTuning.current
        renderer.isStill = reduceMotion
    }

    val isPaused = isHidden || !lifecycle.isAtLeast(Lifecycle.State.RESUMED)
    LaunchedEffect(renderer, isPaused, reduceMotion, size, density, if (reduceMotion) config else Unit) {
        if (size.width <= 0 || size.height <= 0) return@LaunchedEffect
        renderer.resetClock()
        if (isPaused) return@LaunchedEffect
        if (reduceMotion) {
            configure()
            if (renderer.render(System.nanoTime() / 1e9, size.width, size.height, density) != null) frame++
            return@LaunchedEffect
        }
        while (true) {
            withFrameNanos { nanos ->
                configure()
                if (renderer.render(nanos / 1e9, size.width, size.height, density) != null) frame++
            }
        }
    }

    Canvas(
        modifier
            .onSizeChanged { size = it }
            .clearAndSetSemantics {},
    ) {
        @Suppress("UNUSED_EXPRESSION") frame
        val drawn = renderer.frame ?: return@Canvas
        drawRhoOrb(drawn, density, renderer.config.bloom)
    }
}


/** Draws one [RhoOrbFrame]: shadow, membranes, plasma iris, rim light and the swimming lights. */
private fun DrawScope.drawRhoOrb(frame: RhoOrbFrame, scale: Float, bloom: RhoOrbBloom?) {
    val cx = frame.centerX
    val cy = frame.centerY
    val body = frame.radius
    if (body <= 0f || !body.isFinite()) return
    val palette = frame.palette
    val lev = frame.levitation

    fun content() {
        val shadowRise = (1f - lev * 2.5f).coerceIn(0.35f, 1.2f)
        val shadowY = cy + body * (1.26f - lev * 2.2f)
        val shadowAlpha = 0.20f * (1f - lev * 2.5f).coerceIn(0.3f, 1.1f)
        withTransform({
            scale(1f, 0.18f, Offset(cx, shadowY))
        }) {
            drawCircle(
                brush = Brush.radialGradient(
                    0f to Color(0xFF060913).copy(alpha = shadowAlpha),
                    1f to Color(0xFF060913).copy(alpha = 0f),
                    center = Offset(cx, shadowY),
                    radius = body * 0.82f * shadowRise,
                ),
                radius = body * 0.82f * shadowRise,
                center = Offset(cx, shadowY),
            )
        }

        withTransform({
            translate(0f, lev * body)
            scale(1f - frame.squash * 0.5f, 1f + frame.squash, Offset(cx, cy))
        }) {
            val glass = Color(0xFFF4FBFF)
            drawCircle(
                brush = Brush.radialGradient(
                    0f to glass.copy(alpha = 0.03f),
                    0.62f to glass.copy(alpha = 0.05f),
                    0.85f to glass.copy(alpha = 0.13f),
                    0.96f to palette.spark.copy(alpha = 0.42f),
                    1f to glass.copy(alpha = 0f),
                    center = Offset(cx, cy),
                    radius = body,
                ),
                radius = body,
                center = Offset(cx, cy),
            )
            drawCircle(
                brush = Brush.radialGradient(
                    0f to glass.copy(alpha = 0f),
                    0.70f to glass.copy(alpha = 0.03f),
                    0.92f to palette.spark.copy(alpha = 0.16f),
                    1f to glass.copy(alpha = 0f),
                    center = Offset(cx, cy),
                    radius = body * 0.7f,
                ),
                radius = body * 0.7f,
                center = Offset(cx, cy),
            )

            val iris = body * 0.66f
            drawCircle(
                brush = Brush.radialGradient(
                    0f to palette.inner,
                    0.55f to palette.gas,
                    1f to palette.outer,
                    center = Offset(cx, cy),
                    radius = iris,
                ),
                radius = iris,
                center = Offset(cx, cy),
            )
            for (k in 1..3) {
                val ringR = iris * (0.24f + 0.17f * k + 0.03f * sin(frame.clock * 1.7f + k))
                drawCircle(
                    color = palette.spark.copy(alpha = 0.05f + 0.11f * frame.energy),
                    radius = ringR,
                    center = Offset(cx, cy),
                    style = Stroke(width = body * 0.016f),
                )
            }
            drawArc(
                color = palette.spark.copy(alpha = 0.14f + 0.14f * frame.energy),
                startAngle = frame.clock * 42f,
                sweepAngle = 80f,
                useCenter = false,
                topLeft = Offset(cx - iris * 0.72f, cy - iris * 0.72f),
                size = Size(iris * 1.44f, iris * 1.44f),
                style = Stroke(width = body * 0.045f, cap = StrokeCap.Round),
            )
            drawArc(
                color = palette.gas.copy(alpha = 0.16f),
                startAngle = -frame.clock * 31f + 140f,
                sweepAngle = 110f,
                useCenter = false,
                topLeft = Offset(cx - iris * 0.5f, cy - iris * 0.5f),
                size = Size(iris, iris),
                style = Stroke(width = body * 0.03f, cap = StrokeCap.Round),
            )

            val pupil = iris * 0.19f * (0.6f + 0.8f * frame.dilate)
            drawCircle(
                brush = Brush.radialGradient(
                    0f to Color(0xFF0B0F1E).copy(alpha = 0.85f),
                    0.7f to Color(0xFF0B0F1E).copy(alpha = 0.45f),
                    1f to Color(0xFF0B0F1E).copy(alpha = 0f),
                    center = Offset(cx, cy),
                    radius = pupil,
                ),
                radius = pupil,
                center = Offset(cx, cy),
            )
            drawCircle(
                color = palette.inner.copy(alpha = (frame.glow * 0.30f).coerceIn(0f, 0.85f)),
                radius = iris * 0.5f,
                center = Offset(cx, cy),
                blendMode = BlendMode.Screen,
            )

            drawArc(
                color = Color.White.copy(alpha = 0.28f),
                startAngle = 195f,
                sweepAngle = 110f,
                useCenter = false,
                topLeft = Offset(cx - body * 0.94f, cy - body * 0.94f),
                size = Size(body * 1.88f, body * 1.88f),
                style = Stroke(width = body * 0.018f, cap = StrokeCap.Round),
            )

            val dots = frame.dots
            for (i in 0 until RHO_DOT_COUNT) {
                val alpha = dots[i * 4 + 3]
                if (alpha <= 0.01f) continue
                val x = cx + dots[i * 4] * body
                val y = cy + dots[i * 4 + 1] * body
                val head = dots[i * 4 + 2] * body * 0.045f * (0.85f + 0.35f * frame.energy)
                drawCircle(palette.spark.copy(alpha = alpha * 0.22f), radius = head * 2.6f, center = Offset(x, y))
                drawCircle(palette.spark.copy(alpha = alpha * 0.9f), radius = head, center = Offset(x, y))
            }
        }
    }

    val placedBloom = bloom
    if (placedBloom == null) {
        content()
        return
    }
    val edge = if (placedBloom.visible != null) placedBloom.edge(feather = 8.0) else null
    val layer = androidx.compose.ui.graphics.Paint()
    drawContext.canvas.saveLayer(Rect(Offset.Zero, size), layer)
    if (edge != null) {
        val clip = Path().apply {
            addRoundRect(
                RoundRect(
                    rect = Rect(
                        edge.shape.left * scale, edge.shape.top * scale,
                        edge.shape.right * scale, edge.shape.bottom * scale,
                    ),
                    cornerRadius = CornerRadius(edge.corner * scale),
                ),
            )
        }
        clipPath(clip) { content() }
    } else {
        content()
    }
    if (placedBloom.bottom < 1e6f) {
        val bottom = placedBloom.bottom * scale
        val fade = max(0.5f, placedBloom.fade) * scale
        drawRect(
            brush = Brush.verticalGradient(
                0f to Color.Black,
                1f to Color.Transparent,
                startY = bottom - fade,
                endY = bottom,
            ),
            blendMode = BlendMode.DstIn,
        )
    }
    drawContext.canvas.restore()
}

/**
 * A made-up voice for scripted orbs (the Orb settings preview, the lab): phrases of syllables with
 * pauses between them, stressed syllables that make onsets, and a falling intonation with bright
 * consonants for Voice Tone. Levels only: nothing plays.
 */
object RhoOrbVoiceSignal {
    data class Sample(val level: Double, val tone: Double)

    fun sample(time: Double, seed: Double): Sample {
        val period = 3.6
        val clock = time + seed * 1.7
        val phrase = floor(clock / period)
        val local = clock - phrase * period
        val length = 1.7 + 1.1 * hash(phrase, seed)
        val contour = 0.62 - 0.3 * min(1.0, local / length) + 0.12 * sin(local * 2.3 + seed)
        if (local >= length) return Sample(0.0, contour)
        val edges = smooth(local / 0.12) * smooth((length - local) / 0.25)
        val beat = local * (4.2 + 0.8 * hash(phrase + 9, seed))
        val syllable = floor(beat)
        val within = beat - syllable
        val shape = sin(PI * within).pow(1.5)
        val stress = 0.5 + 0.5 * hash(syllable + phrase * 31, seed)
        val hiss = if (hash(syllable * 7 + phrase, seed + 3) > 0.72) 0.35 * (1 - shape) else 0.0
        val level = edges * (0.15 + 0.75 * shape * stress)
        return Sample(level, min(1.0, max(0.0, contour + hiss + 0.15 * (stress - 0.5))))
    }

    private fun hash(n: Double, seed: Double): Double {
        val x = sin(n * 12.9898 + seed * 78.233) * 43758.5453
        return x - floor(x)
    }

    private fun smooth(x: Double): Double {
        val t = max(0.0, min(1.0, x))
        return t * t * (3 - 2 * t)
    }
}
