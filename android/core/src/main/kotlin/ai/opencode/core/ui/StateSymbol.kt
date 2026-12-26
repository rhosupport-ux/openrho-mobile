package ai.opencode.core.ui

import ai.opencode.core.motion.rememberReduceMotion
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.withSaveLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp

/**
 * One hand-drawn state symbol. A new [name] draws itself stroke by stroke and makes its small
 * movement; "works" moves for as long as it stands. Nothing moves under Reduce Motion or while
 * [still]. Each new value of [presses] is one touch: it sinks and springs back. The words stand
 * beside it, so it is silent for TalkBack.
 */
@Composable
fun StateSymbol(
    name: String,
    size: Dp,
    color: Color,
    modifier: Modifier = Modifier,
    still: Boolean = false,
    presses: Int = 0,
    /** Which hand-drawn set: the states, or the step signs. */
    file: String = "state-symbols",
    /** Draws itself on arrival even where it is the first one shown. */
    draws: Boolean = false,
) {
    val drawings = StateSymbolDrawings.shared(LocalContext.current, file) ?: return
    val drawing = drawings.drawing(name, size.value) ?: return
    val holds = still || rememberReduceMotion()
    // The first symbol a place shows just stands; only a change draws itself.
    val shown = remember { arrayOf(name) }
    val time = remember { mutableFloatStateOf(0f) }
    val arrives = remember(name) { draws || shown[0] != name }
    LaunchedEffect(name, holds) {
        shown[0] = name
        time.floatValue = 0f
        if (holds) return@LaunchedEffect
        val end = if (drawing.always.isNotEmpty()) Float.POSITIVE_INFINITY else if (arrives) drawings.arrivalEnd(drawing) else 0f
        val start = withFrameNanos { it }
        while (time.floatValue < end) time.floatValue = withFrameNanos { (it - start) / 1_000_000f }
    }
    val sink = remember { Animatable(1f) }
    LaunchedEffect(presses) {
        if (presses == 0 || holds) return@LaunchedEffect
        sink.animateTo(drawings.press.scale, tween(drawings.press.ms, easing = LinearOutSlowInEasing))
        sink.animateTo(1f, spring(dampingRatio = 0.5f, stiffness = Spring.StiffnessMediumLow))
    }
    val ink = when (drawings.colour[name]) {
        "--rb-amber" -> OpenCodeTheme.colors.warning
        "--rb-red" -> OpenCodeTheme.colors.destructive
        else -> color
    }
    val part = remember { Path() }
    val measure = remember { PathMeasure() }
    Canvas(
        modifier.size(size).graphicsLayer {
            scaleX = sink.value
            scaleY = sink.value
        },
    ) {
        val pen = Stroke(drawings.revealWidth(size.value), cap = StrokeCap.Round, join = StrokeJoin.Round)
        val middle = drawings.box / 2
        scale(this.size.width / drawings.box, pivot = Offset.Zero) {
            drawing.strokes.forEachIndexed { index, line ->
                val pose = if (holds) StateSymbolDrawings.Pose() else drawings.pose(drawing, index, time.floatValue, arrives)
                if (pose.opacity <= 0f || pose.drawn <= 0f) return@forEachIndexed
                val about = (drawing.hover + drawing.always).firstOrNull { index in it.strokes }?.about
                val inkPath = StateSymbolDrawings.path(line.ink)
                translate(pose.x, pose.y) {
                    rotate(pose.turn, Offset(about?.getOrNull(0) ?: middle, about?.getOrNull(1) ?: middle)) {
                        if (pose.drawn >= 1f) {
                            drawPath(inkPath, ink, alpha = pose.opacity.coerceIn(0f, 1f))
                        } else {
                            part.reset()
                            measure.setPath(StateSymbolDrawings.path(line.d), false)
                            measure.getSegment(0f, measure.length * pose.drawn, part, true)
                            drawContext.canvas.withSaveLayer(Rect(-drawings.box, -drawings.box, drawings.box * 2, drawings.box * 2), Paint()) {
                                drawPath(inkPath, ink, alpha = pose.opacity.coerceIn(0f, 1f))
                                drawPath(part, Color.Black, style = pen, blendMode = BlendMode.DstIn)
                            }
                        }
                    }
                }
            }
        }
    }
}
