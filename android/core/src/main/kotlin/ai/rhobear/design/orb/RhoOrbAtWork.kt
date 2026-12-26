// The Rho orb, small, at work or in a call. The drawing is RhoOrbModel.kt; this file only puts it on an Android screen.
package ai.rhobear.design.orb

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay

/**
 * Put the word beside it yourself, in your own text style; the orb reads it out ([word]; null says the state).
 *
 * @param tools how many tools this turn has used; each new one lights a ball.
 * @param level how loud the voice is now, 0 to 1. Asked once per picture, so a call does not recompose.
 * @param still the phone's animations are off: one still picture. Show the word then.
 */
@Composable
fun RhoOrbAtWork(
    state: RhoOrbWork,
    ink: Color,
    ball: Color,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp,
    tools: Int = 0,
    muted: Boolean = false,
    word: String? = null,
    good: Color = Color(0xFF14713D),
    bad: Color = Color(0xFFC0343A),
    still: Boolean = false,
    level: (() -> Double)? = null,
) {
    val orb = remember { RhoOrbModel(state, tools, muted, level?.invoke()) }
    val voice by rememberUpdatedState(level)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var picture by remember { mutableIntStateOf(0) }
    LaunchedEffect(orb, state, tools, muted, still, lifecycle) {
        orb.set(state, tools, muted)
        if (still) {
            orb.rest()
            picture++
            return@LaunchedEffect
        }
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            var last = withFrameNanos { it }
            while (!orb.finished) {
                delay(1000L / orb.state.move.fps - 8) // the next frame of the screen after this
                val at = withFrameNanos { it }
                orb.level = voice?.invoke()
                orb.step(((at - last) / 1e9).coerceIn(0.0, .1))
                last = at
                picture++
            }
        }
    }
    val listens = muted && state == RhoOrbWork.Listening
    val said = (word ?: if (listens) RhoOrbWork.Muted.word else state.word) + if (muted && !listens && state != RhoOrbWork.Muted) ", muted" else ""
    // Rho's balls are the small glossy blue ones everywhere, as on the desktop's first start; only an end changes them.
    val accent = when (state) {
        RhoOrbWork.Done -> good
        RhoOrbWork.Failed -> bad
        else -> blueBall
    }
    Canvas(
        modifier
            .size(size)
            // A layer of its own: what a ball cuts away must not cut the screen behind the orb.
            .graphicsLayer(compositingStrategy = CompositingStrategy.Offscreen)
            .clearAndSetSemantics {
                contentDescription = said
                liveRegion = LiveRegionMode.Polite
            },
    ) {
        picture // read here: a new picture draws again without recomposing
        orb.scene(size.value.toDouble(), density.toDouble()).forEach { mark(it, ink, accent) }
    }
}

private val blueBall = Color(0xFF3D9BFF)
private val gloss = listOf(Color(0xFFF2FAFF), Color(0xFF6FC4FF), Color(0xFF0F4FE0))

private fun DrawScope.mark(mark: RhoOrbMark, ink: Color, accent: Color) {
    fun Double.px() = (this * density).toFloat()
    fun colour(tone: RhoOrbTone) = if (tone == RhoOrbTone.ball) accent else ink.takeIf { tone == RhoOrbTone.ink } ?: Color.Black
    fun blend(tone: RhoOrbTone) = if (tone == RhoOrbTone.cut) BlendMode.DstOut else BlendMode.SrcOver
    when (mark) {
        is RhoOrbMark.Dot -> {
            val centre = Offset(mark.x.px(), mark.y.px())
            val radius = mark.radius.px()
            if (mark.tone == RhoOrbTone.ball && accent == blueBall && radius > 0f) {
                // Lit from the upper left.
                val light = Brush.radialGradient(gloss, center = centre - Offset(radius * .35f, radius * .35f), radius = radius * 1.5f)
                drawCircle(light, radius, centre, mark.alpha.toFloat())
            } else {
                drawCircle(colour(mark.tone), radius, centre, mark.alpha.toFloat(), blendMode = blend(mark.tone))
            }
        }
        is RhoOrbMark.Pixel -> {
            val side = mark.side.toFloat()
            if (side < 3) {
                drawRect(ink, Offset(mark.x.toFloat(), mark.y.toFloat()), Size(side, side), mark.alpha.toFloat())
            } else {
                drawCircle(ink, side / 2, Offset(mark.x.toFloat() + side / 2, mark.y.toFloat() + side / 2), mark.alpha.toFloat())
            }
        }
        is RhoOrbMark.Line -> {
            val path = Path().apply {
                moveTo(mark.points[0].px(), mark.points[1].px())
                for (i in 2 until mark.points.size step 2) lineTo(mark.points[i].px(), mark.points[i + 1].px())
            }
            val stroke = Stroke(mark.width.px(), cap = StrokeCap.Round, join = StrokeJoin.Round)
            drawPath(path, colour(mark.tone), mark.alpha.toFloat(), stroke, blendMode = blend(mark.tone))
        }
    }
}
