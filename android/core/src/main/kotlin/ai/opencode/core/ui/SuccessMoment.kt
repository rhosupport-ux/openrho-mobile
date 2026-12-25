package ai.opencode.core.ui

import ai.opencode.core.haptics.Haptic
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.motion.Confetti
import ai.opencode.core.motion.SuccessTimeline
import ai.opencode.core.motion.rememberReduceMotion
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import kotlinx.coroutines.delay

/** What the moment stands for. The words are the caller's: "Connected to Studio", never a bare "Success". */
sealed interface SuccessState {
    val words: String

    /** [done] of [of] real steps are behind us, the last of which is the success itself. */
    data class Connecting(override val words: String, val done: Int, val of: Int) : SuccessState
    data class Connected(override val words: String) : SuccessState
    /** [words] say why, and what to do now. */
    data class Failed(override val words: String) : SuccessState
}

/** How much a success is worth: big for a first, small for every later one. */
enum class Celebration { Big, Small }

/** One moment as it runs: the timeline, the time, and the confetti once the circle has closed. */
@Stable
internal class SuccessRun(
    private val celebration: Celebration,
    private val colors: Int,
    private val onChecked: () -> Unit,
    private val onFinished: () -> Unit,
) {
    var timeline by mutableStateOf<SuccessTimeline?>(null)
        private set
    var now by mutableDoubleStateOf(0.0)
        private set
    var confetti by mutableStateOf<Confetti?>(null)
        private set
    var hasSucceeded by mutableStateOf(false)
        private set
    private var hasChecked = false
    private var hasFinished = false

    val confettiTime: Double get() = now - (timeline?.checkedAt ?: now)

    /** Plays [state] to its end. Called again whenever it, or whether anybody can see it, changes. */
    suspend fun run(state: SuccessState, isVisible: Boolean, reduceMotion: Boolean) {
        now = frame()
        val timeline = timeline ?: SuccessTimeline(now).also { timeline = it }
        when (state) {
            is SuccessState.Connecting -> timeline.step(state.done, state.of, now)
            is SuccessState.Failed -> timeline.fail(now)
            // Nobody should miss it: the moment waits until the app is in front.
            is SuccessState.Connected -> if (isVisible) timeline.succeed(now) else timeline.hold(now)
        }
        hasSucceeded = timeline.succeededAt != null
        if (reduceMotion && hasSucceeded) check(withConfetti = false)
        while (!reduceMotion && (timeline.moves(now) || confettiRuns())) {
            now = frame()
            if ((timeline.checkedAt ?: Double.MAX_VALUE) <= now) check(withConfetti = true)
        }
        val leaves = timeline.leavesAt ?: return
        delay(((leaves - now) * 1000).toLong().coerceAtLeast(0))
        finish()
    }

    /** The next screen, once: by itself, or sooner by a tap after the success. */
    fun finish() {
        if (!hasSucceeded || hasFinished) return
        hasFinished = true
        onFinished()
    }

    private fun check(withConfetti: Boolean) {
        if (hasChecked) return
        hasChecked = true
        if (withConfetti) confetti = if (celebration == Celebration.Big) Confetti.fall(colors, SEED) else Confetti.burst(colors, SEED)
        onChecked()
    }

    private fun confettiRuns() = confetti?.let { confettiTime < it.lasts } ?: false
    private suspend fun frame() = withFrameNanos { it / 1e9 }

    private companion object {
        const val SEED = 7
    }
}

/**
 * "It worked", the one way the app says it: the circle forms with the real steps, closes on a proven connection, gets its
 * check and a light tap, and stays about a second and a half ([SuccessTimeline]). Confetti falls over the whole area for
 * a first and bursts out of the check for later ones ([Celebration]). Save the connection at once; only the next screen
 * waits for [onFinished], which a tap brings sooner once it succeeded. A failure leaves the circle open and says why.
 *
 * Never for a switch, a save or a tap. Fills its place and draws over it; nothing under it is blocked before the success.
 */
@Composable
fun SuccessMoment(
    state: SuccessState,
    celebration: Celebration,
    modifier: Modifier = Modifier,
    markSize: Dp = 88.dp,
    onFinished: () -> Unit,
) {
    val reduceMotion = rememberReduceMotion()
    val colors = OpenCodeTheme.colors
    val pieces = confettiPieces()
    val haptics = remember { dependency(HapticsClient) }
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val isVisible = lifecycle.isAtLeast(Lifecycle.State.RESUMED)
    val finished by rememberUpdatedState(onFinished)
    val run = remember { SuccessRun(celebration, pieces.size, onChecked = { haptics.play(Haptic.success) }, onFinished = { finished() }) }
    LaunchedEffect(state, isVisible, reduceMotion) { run.run(state, isVisible, reduceMotion) }
    Box(
        modifier.fillMaxSize().then(
            // Only once it succeeded: before that a tap belongs to what is underneath, and ends nothing.
            if (run.hasSucceeded) Modifier.pointerInput(Unit) { detectTapGestures { run.finish() } } else Modifier,
        ),
        contentAlignment = Alignment.Center,
    ) {
        Column(Modifier.padding(horizontal = 32.dp), Arrangement.spacedBy(20.dp), Alignment.CenterHorizontally) {
            val failed = state is SuccessState.Failed
            Canvas(Modifier.size(markSize)) {
                val frame = run.timeline?.frame(run.now, reduceMotion) ?: return@Canvas
                mark(frame, track = colors.border, line = if (failed) colors.danger else colors.accent)
                if (celebration == Celebration.Small) run.confetti?.let { confetti(it, run.confettiTime, pieces, size * 3f, center) }
            }
            Text(
                state.words,
                Modifier.clearAndSetSemantics {
                    contentDescription = state.words
                    // Heard once, when it is decided; the steps in between stay quiet.
                    if (state !is SuccessState.Connecting) liveRegion = if (failed) LiveRegionMode.Assertive else LiveRegionMode.Polite
                },
                style = OpenCodeTextStyles.headline,
                color = colors.text,
                textAlign = TextAlign.Center,
            )
        }
        if (celebration == Celebration.Big) {
            Canvas(Modifier.fillMaxSize()) { run.confetti?.let { confetti(it, run.confettiTime, pieces, size, center) } }
        }
    }
}

/**
 * The big confetti once, over whatever it is laid on, where a screen of its own says "it worked" (the phone paired). Not
 * under Reduce Motion, and it stops drawing when the last piece is out.
 */
@Composable
fun ConfettiFall(modifier: Modifier = Modifier) {
    if (rememberReduceMotion()) return
    val pieces = confettiPieces()
    val fall = remember { Confetti.fall(pieces.size, 7) }
    var time by remember { mutableDoubleStateOf(0.0) }
    LaunchedEffect(Unit) {
        val start = withFrameNanos { it }
        while (time < fall.lasts) time = (withFrameNanos { it } - start) / 1e9
    }
    if (time < fall.lasts) Canvas(modifier.fillMaxSize()) { confetti(fall, time, pieces, size, center) }
}

@Composable
private fun confettiPieces(): List<Color> = with(OpenCodeTheme.colors) { listOf(accent, warning, syntaxString, syntaxNumber, syntaxType) }

internal fun DrawScope.mark(frame: SuccessTimeline.Frame, track: Color, line: Color) = scale(frame.scale.toFloat()) {
    val stroke = Stroke(size.minDimension * 0.07f, cap = StrokeCap.Round, join = StrokeJoin.Round)
    val inset = stroke.width / 2
    val box = Size(size.width - stroke.width, size.height - stroke.width)
    drawArc(track, 0f, 360f, false, Offset(inset, inset), box, style = Stroke(stroke.width))
    drawArc(line, -90f, (360 * frame.circle).toFloat(), false, Offset(inset, inset), box, style = stroke)
    if (frame.check <= 0) return@scale
    // The house's check, in its own 24-unit square (rhobear-design successMark).
    val unit = size.minDimension / 24
    val check = Path().apply {
        moveTo(7f * unit, 12.4f * unit)
        lineTo(10.3f * unit, 15.7f * unit)
        lineTo(17.2f * unit, 8.8f * unit)
    }
    val measure = PathMeasure().apply { setPath(check, false) }
    val drawn = Path().also { measure.getSegment(0f, (measure.length * frame.check).toFloat(), it) }
    drawPath(drawn, line, style = stroke)
}

/** [pieces] over an area of [area] around [middle], which may be larger than what is drawn on. */
internal fun DrawScope.confetti(confetti: Confetti, time: Double, pieces: List<Color>, area: Size, middle: Offset) {
    val left = middle.x - area.width / 2
    val top = middle.y - area.height / 2
    val bit = Size(5.dp.toPx(), 9.dp.toPx())
    for (piece in confetti.pieces) {
        val place = piece.place(time, area.width.toDouble(), area.height.toDouble()) ?: continue
        val at = Offset(left + place.x.toFloat(), top + place.y.toFloat())
        rotate(place.turn.toFloat(), at) {
            drawRect(pieces[piece.color], Offset(at.x - bit.width / 2, at.y - bit.height / 2), bit, alpha = place.opacity.toFloat())
        }
    }
}
