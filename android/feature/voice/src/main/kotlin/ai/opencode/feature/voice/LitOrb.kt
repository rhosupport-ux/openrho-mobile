// OpenRho origin: new file, our own orb with a light in it, for the call. The sums are LitOrb.swift's: change both.
package ai.opencode.feature.voice

import ai.rhobear.design.orb.RhoOrbWork
import androidx.compose.foundation.Canvas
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PointMode
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/** How the light runs in one moment of a call. Everything glides from one to the next. */
internal class LitOrbMove(
    /** Turns a second. */
    val speed: Double,
    val power: Double,
    /** How wide each of the three lights is. */
    val spread: Double,
    /** 1: they run round the edge; 0: they wander through the middle. */
    val edge: Double,
    /** A line of light going up and down. */
    val scan: Double = 0.0,
    /** They swell and fade slowly, waiting. */
    val beat: Double = 0.0,
) {
    fun toward(to: LitOrbMove, k: Double) = LitOrbMove(
        speed + (to.speed - speed) * k, power + (to.power - power) * k, spread + (to.spread - spread) * k,
        edge + (to.edge - edge) * k, scan + (to.scan - scan) * k, beat + (to.beat - beat) * k,
    )

    companion object {
        fun of(work: RhoOrbWork) = when (work) {
            RhoOrbWork.Speaking -> LitOrbMove(.20, 1.0, .80, .12)
            RhoOrbWork.Thinking -> LitOrbMove(.50, .95, .46, .92)
            RhoOrbWork.Tool -> LitOrbMove(.90, 1.0, .36, .65)
            RhoOrbWork.Searching -> LitOrbMove(.14, .55, .60, .60, scan = 1.0)
            RhoOrbWork.Waiting -> LitOrbMove(.08, 1.0, .95, .0, beat = 1.0)
            RhoOrbWork.Interrupted -> LitOrbMove(.30, .75, .40, 1.0)
            else -> LitOrbMove(.10, .86, .72, .80)
        }
    }
}

/** The light in the orb: time, the call's moment and the voice in, a brightness at every place out. */
internal class LitOrbModel(work: RhoOrbWork, muted: Boolean) {
    var move = LitOrbMove.of(work)
        private set
    /** 0 the theme's colour, 1 red: the microphone is off. */
    var red = if (muted) 1.0 else 0.0
        private set
    /** The voice, quick to rise and slow to fall. */
    var loud = 0.0
        private set
    private var phase = .2
    private var time = 0.0
    private var ripple = 0.0
    private val x = DoubleArray(3)
    private val y = DoubleArray(3)
    private val strength = DoubleArray(3)
    private var width = 1.0

    init {
        place()
    }

    fun step(passed: Double, work: RhoOrbWork, muted: Boolean, level: Double) {
        move = move.toward(LitOrbMove.of(work), 1 - exp(-passed * 5))
        red += ((if (muted) 1.0 else 0.0) - red) * (1 - exp(-passed * 9))
        val heard = level.coerceIn(0.0, 1.0)
        loud += (heard - loud) * (1 - exp(-passed * if (heard > loud) 18 else 6))
        time += passed
        phase += move.speed * (1 + .9 * loud) * passed
        ripple += (.9 + .8 * loud) * passed
        place()
    }

    /** Animations off: one picture for each moment. */
    fun rest(work: RhoOrbWork, muted: Boolean) {
        move = LitOrbMove.of(work)
        red = if (muted) 1.0 else 0.0
        loud = .3
        phase = .4
        time = .7
        ripple = .8
        place()
    }

    private fun place() {
        for (i in 0..2) {
            val push = .85 + .3 * loud
            val round = TURN * phase - i * .62
            x[i] = mix(.60 * push * cos(TURN * phase * RIGHT[i] + i * 2.1), .84 * cos(round), move.edge)
            y[i] = mix(.56 * push * sin(TURN * phase * DOWN[i] + i * 1.3), .84 * sin(round), move.edge)
            strength[i] = min(1.0, move.power * SHARE[i] * (1 - .35 * move.beat * (1 - sin(TURN * time * .35))))
        }
        width = .20 + .34 * move.spread * (.55 + .55 * loud) + .10 * move.edge * loud
    }

    /** At a place in the orb (its middle is 0, its edge 1), from 0 to 1. */
    fun brightness(px: Double, py: Double): Double {
        val far = sqrt(px * px + py * py)
        val high = sqrt(max(0.0, 1 - far * far))
        val bentX = px + .17 * move.spread * sin(3.1 * py + TURN * phase * .7 + 1)
        val bentY = py + .17 * move.spread * cos(2.7 * px - TURN * phase * .5)
        var dark = 1.0
        for (i in 0..2) {
            val dx = bentX - x[i]
            val dy = bentY - y[i]
            dark *= 1 - strength[i] * exp(-(dx * dx + dy * dy) / (width * width))
        }
        var light = .90 * smooth((1 - dark - .04) / .96)
        light *= 1 + .28 * loud * move.power * (1 - move.edge) * sin(TURN * (far * 1.5 - ripple))
        if (move.scan > .01) {
            val line = (py + .85 * cos(TURN * time * .55)) / .13
            light += .9 * move.scan * exp(-line * line)
        }
        light *= .5 + .5 * high // a ball: less of it shows toward the edge
        light += .07 + .10 * max(0.0, -.5 * px - .6 * py + .62 * high)
        light += .30 * far * far * far * far * far * far * far * (.25 + .75 * max(0.0, -.6 * px - .8 * py))
        return light.coerceIn(0.0, 1.0)
    }

    private companion object {
        const val TURN = PI * 2
        val RIGHT = doubleArrayOf(1.0, -.62, .41)
        val DOWN = doubleArrayOf(.73, .90, -.55)
        val SHARE = doubleArrayOf(1.0, .82, .66)

        fun mix(a: Double, b: Double, k: Double) = a + (b - a) * k

        fun smooth(x: Double): Double {
            val t = x.coerceIn(0.0, 1.0)
            return t * t * (3 - 2 * t)
        }
    }
}

/** The orb's colours, all made from one: the theme's orb colour, or red. */
internal class LitOrbInk(accent: Color, red: Double) {
    val base = mixed(deep(accent), RED, red.toFloat().coerceIn(0f, 1f))
    val bodyLit = mixed(base, Color.Black, .70f)
    val bodyDark = mixed(base, Color.Black, .92f)
    val rim = mixed(base, Color.White, .70f)

    /** The dot at a brightness. */
    fun dot(light: Float): Color = when {
        light < .42f -> mixed(mixed(base, Color.Black, .58f), base, light / .42f)
        light < .74f -> mixed(base, mixed(base, Color.White, .60f), (light - .42f) / .32f)
        else -> mixed(mixed(base, Color.White, .60f), mixed(base, Color.White, .96f), (light - .74f) / .26f)
    }.copy(alpha = .30f + .70f * light)

    private companion object {
        /** Straight between two colours, as on the iPhone (Compose's own lerp goes through Oklab). */
        fun mixed(a: Color, b: Color, k: Float) = Color(a.red + (b.red - a.red) * k, a.green + (b.green - a.green) * k, a.blue + (b.blue - a.blue) * k)

        val RED = Color(.84f, .20f, .24f)

        /** A pale accent (a night theme's) with its colour back in it. */
        fun deep(accent: Color): Color {
            val most = max(accent.red, max(accent.green, accent.blue))
            val less = .4f * min(accent.red, min(accent.green, accent.blue))
            if (most <= less) return accent
            val back = most / (most - less)
            return Color((accent.red - less) * back, (accent.green - less) * back, (accent.blue - less) * back)
        }
    }
}

/**
 * Our orb in a call: a ball of dots that fills its place, with light running through it. The light follows what the call
 * does and the voice that speaks; muted, all of it is red.
 *
 * @param level how loud the voice is now, 0 to 1. Asked once per picture, so a call does not recompose.
 * @param still the phone's animations are off: one still picture. After the end the light runs on until the window goes.
 */
@Composable
internal fun LitOrb(work: RhoOrbWork, muted: Boolean, accent: Color, placed: () -> RhoOrbBloom, still: Boolean, level: () -> Double, modifier: Modifier = Modifier) {
    val orb = remember { LitOrbModel(work, muted) }
    val voice by rememberUpdatedState(level)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var picture by remember { mutableIntStateOf(0) }
    LaunchedEffect(orb, work, muted, still, lifecycle) {
        if (still) {
            orb.rest(work, muted)
            picture++
            return@LaunchedEffect
        }
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            var last = withFrameNanos { it }
            while (true) {
                delay(1000L / PICTURES - 8) // the next frame of the screen after this
                val at = withFrameNanos { it }
                orb.step(((at - last) / 1e9).coerceIn(0.0, .1), work, muted, voice())
                last = at
                picture++
            }
        }
    }
    Canvas(modifier) {
        picture // read here: a new picture draws again without recomposing
        placed().let { litOrb(orb, LitOrbInk(accent, orb.red), Offset(it.center.x * density, it.center.y * density), it.radius * density, it.across) }
    }
}

private fun DrawScope.litOrb(orb: LitOrbModel, ink: LitOrbInk, middle: Offset, radius: Float, across: Int) {
    if (radius < 1) return
    val glow = radius * GLOW
    val strong = (.10 + .25 * orb.loud * orb.move.power).toFloat()
    drawCircle(
        Brush.radialGradient(
            0f to ink.base.copy(alpha = strong), 1 / GLOW to ink.base.copy(alpha = strong), (1 + GLOW) / 2 / GLOW to ink.base.copy(alpha = strong / 4), 1f to ink.base.copy(alpha = 0f),
            center = middle, radius = glow,
        ),
        glow, middle,
    )
    val sun = Offset(middle.x - .35f * radius, middle.y - .45f * radius)
    drawCircle(Brush.radialGradient(listOf(ink.bodyLit, ink.bodyDark), sun, radius * 1.5f), radius, middle)

    val pitch = 2.0 / across
    val dots = Array(SHADES) { ArrayList<Offset>() }
    for (row in 0 until across) for (column in 0 until across) {
        val x = (column + .5) * pitch - 1
        val y = (row + .5) * pitch - 1
        if (x * x + y * y >= .955) continue
        dots[(orb.brightness(x, y) * SHADES).toInt().coerceAtMost(SHADES - 1)] += Offset(middle.x + (x * radius).toFloat(), middle.y + (y * radius).toFloat())
    }
    dots.forEachIndexed { shade, places ->
        if (places.isEmpty()) return@forEachIndexed
        val light = (shade + .5f) / SHADES
        drawPoints(places, PointMode.Points, ink.dot(light), strokeWidth = ((.20 + .27 * light) * pitch).toFloat() * radius * 2, cap = StrokeCap.Round)
    }
    val line = max(density, radius * .02f)
    drawCircle(
        Brush.linearGradient(listOf(ink.rim.copy(alpha = .75f), ink.rim.copy(alpha = .16f)), Offset(middle.x - .6f * radius, middle.y - .8f * radius), Offset(middle.x + .3f * radius, middle.y + .4f * radius)),
        radius - line / 2, middle, style = Stroke(line),
    )
}

private const val PICTURES = 30
private const val SHADES = 20
private const val GLOW = 1.16f
