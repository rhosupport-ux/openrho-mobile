package ai.opencode.core.ui

import ai.opencode.core.motion.AmbientClock
import ai.opencode.core.motion.rememberReduceMotion
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp

/**
 * Grey shapes in the form of what is coming, for every first read of a list, a page or a session
 * (iOS `LoadingShapes`, and the desktop's). A spinner stays for a button or a row that works. Never
 * drawn over old content.
 */
object LoadingShapes {
    /** A read that is over by then shows nothing at all. */
    const val waitMillis = 250
    const val fadeInMillis = 200

    /** The light crosses a bar once in this many seconds, all bars in step. */
    const val sweepSeconds = 1.8

    /** The bars' lengths, as fractions of the row, in turn. */
    val lengths = listOf(0.72f, 0.54f, 0.8f, 0.46f, 0.64f)

    /**
     * Where the light's middle is, in bar widths from the bar's left edge, at [phase] of a sweep. It
     * enters before the bar's start and leaves past its end, in reading direction.
     */
    fun lightCentre(phase: Float, rightToLeft: Boolean): Float {
        val travelled = -0.5f + 2 * phase
        return if (rightToLeft) 1 - travelled else travelled
    }
}

/** Nothing for [LoadingShapes.waitMillis], then in. */
@Composable
private fun Modifier.appearsLate(waits: Boolean): Modifier {
    val shown = remember { Animatable(if (waits) 0f else 1f) }
    LaunchedEffect(Unit) {
        shown.animateTo(1f, tween(LoadingShapes.fadeInMillis, delayMillis = LoadingShapes.waitMillis, easing = LinearEasing))
    }
    return graphicsLayer { alpha = shown.value }
}

/**
 * One grey bar, [fraction] of the width it gets, with a soft light that crosses it (still under
 * Reduce Motion and while [paused]). Hidden from TalkBack: its list or page says what loads.
 *
 * [waits] is off where a tap asked for it, or where the parent already waits.
 */
@Composable
fun LoadingBar(
    fraction: Float,
    modifier: Modifier = Modifier,
    height: Dp = 12.dp,
    corner: Dp = 6.dp,
    trailing: Boolean = false,
    waits: Boolean = true,
    reducedMotion: Boolean = rememberReduceMotion(),
    paused: Boolean = LocalScreenCovered.current,
) {
    val grey = OpenCodeTheme.colors.tertiaryText
    val base = grey.copy(alpha = grey.alpha * 0.35f)
    val shine = grey.copy(alpha = grey.alpha * 0.2f)
    val sweeps = !reducedMotion && !paused
    val sweep = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(sweeps) {
        if (!sweeps) return@LaunchedEffect
        while (true) {
            withFrameNanos { sweep.floatValue = AmbientClock.phase(AmbientClock.mediaTime(), LoadingShapes.sweepSeconds).toFloat() }
        }
    }
    Canvas(modifier.fillMaxWidth().height(height).appearsLate(waits).clearAndSetSemantics {}) {
        val rightToLeft = layoutDirection == LayoutDirection.Rtl
        val width = size.width * fraction
        if (width <= 0f) return@Canvas
        val origin = Offset(if (rightToLeft != trailing) size.width - width else 0f, 0f)
        val bar = Size(width, size.height)
        val radius = CornerRadius(corner.toPx())
        drawRoundRect(base, topLeft = origin, size = bar, cornerRadius = radius)
        if (sweeps) {
            val centre = origin.x + width * LoadingShapes.lightCentre(sweep.floatValue, rightToLeft)
            val light = Brush.horizontalGradient(
                0f to Color.Transparent, 0.5f to shine, 1f to Color.Transparent,
                startX = centre - width / 2, endX = centre + width / 2,
            )
            drawRoundRect(light, topLeft = origin, size = bar, cornerRadius = radius)
        }
    }
}

/** Rows of a list or page that is read for the first time. [label] is what TalkBack says. */
@Composable
fun LoadingRows(label: String, modifier: Modifier = Modifier, count: Int = 5) {
    Column(
        modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = label },
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        repeat(count) { LoadingBar(LoadingShapes.lengths[it % LoadingShapes.lengths.size]) }
    }
}

/** [LoadingRows] with a page's own edges, for a whole page. */
@Composable
fun LoadingPage(label: String, modifier: Modifier = Modifier) {
    LoadingRows(label, modifier.padding(horizontal = 20.dp, vertical = 20.dp), count = 8)
}

/**
 * A session that is still being read: what the person wrote at the trailing edge, an answer below
 * it, twice. The transcript waits and fades it in itself, from when the load began.
 */
@Composable
fun LoadingSession(modifier: Modifier = Modifier, paused: Boolean = false) {
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(28.dp)) {
        for (asked in listOf(0.62f, 0.44f)) {
            LoadingBar(asked, height = 40.dp, corner = 18.dp, trailing = true, waits = false, paused = paused)
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                for (line in listOf(0.92f, 0.8f, 0.5f)) LoadingBar(line, waits = false, paused = paused)
            }
        }
    }
}
