// The recipe of the small orb: state and time in, circles and lines out. The same sums as orb-scene.js, held to the same
// numbers by golden.txt: change orb-scene.js first, then this file and RhoOrbModel.swift.
package ai.rhobear.design.orb

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

internal class RhoOrbMove(
    val fps: Int,
    var turn: Double = 0.0,
    var speed: Double = 0.0,
    var orbit: Double = 1.0,
    var breath: Double = 0.0,
    var scan: Double = 0.0,
    var ink: Double = 1.0,
    var wave: Double = 0.0,
) {
    fun copy() = RhoOrbMove(fps, turn, speed, orbit, breath, scan, ink, wave)

    fun near(to: RhoOrbMove, k: Double) {
        turn += (to.turn - turn) * k
        speed += (to.speed - speed) * k
        orbit += (to.orbit - orbit) * k
        breath += (to.breath - breath) * k
        scan += (to.scan - scan) * k
        ink += (to.ink - ink) * k
        wave += (to.wave - wave) * k
    }
}

/** What the orb shows. [lasts] = seconds until nothing moves any more; null keeps moving. */
enum class RhoOrbWork(val word: String, internal val lasts: Double?, internal val move: RhoOrbMove) {
    Thinking("Thinking", null, RhoOrbMove(15, turn = .16, speed = .22)),
    Tool("Using a tool", null, RhoOrbMove(17, turn = .16, speed = .8, orbit = .93)),
    Searching("Searching", null, RhoOrbMove(17, scan = 1.0)),
    Writing("Writing", null, RhoOrbMove(15, turn = .05, speed = .1, orbit = .84, breath = 1.0)),
    Waiting("Waiting for you", null, RhoOrbMove(12, orbit = .93, ink = .75)),
    Done("Done", 1.0, RhoOrbMove(24, speed = 1.4)),
    Failed("That did not work", 1.3, RhoOrbMove(24, ink = .5)),
    Listening("Listening", null, RhoOrbMove(20, speed = .06, wave = -1.0)),
    Speaking("Speaking", null, RhoOrbMove(20, speed = .16, orbit = .88, wave = 1.0)),
    Interrupted("Interrupted", .8, RhoOrbMove(24, orbit = .76, ink = .8)),
    Muted("Muted", .7, RhoOrbMove(20, orbit = .76, ink = .5)),
}

internal enum class RhoOrbTone { ink, ball, cut }

internal sealed interface RhoOrbMark {
    data class Dot(val x: Double, val y: Double, val radius: Double, val tone: RhoOrbTone, val alpha: Double) : RhoOrbMark

    /** Whole pixels, not dp. */
    data class Pixel(val x: Double, val y: Double, val side: Double, val alpha: Double) : RhoOrbMark

    /** x, y, x, y ... */
    data class Line(val points: List<Double>, val width: Double, val tone: RhoOrbTone, val alpha: Double) : RhoOrbMark
}

internal class RhoOrbModel(state: RhoOrbWork = RhoOrbWork.Thinking, private var tools: Int = 0, private var muted: Boolean = false, var level: Double? = null) {
    var state = pick(state, muted)
        private set
    private val now = this.state.move.copy()
    private var time = 0.0
    private var since = 0.0
    private var turned = 0.0
    private var round = .6
    private var lit = if (tools > 0) 1.0 else 0.0
    private var rippled = 0.0
    private var loud = level ?: .5
    private var slash = if (struck) 1.0 else 0.0
    private var pushed = 0.0
    private var still = false

    private val struck get() = muted || state == RhoOrbWork.Muted

    /** Nothing moves any more: the clock can stop. */
    val finished get() = state.lasts?.let { since > it } ?: false

    /** Muted while it listens is a state of its own; muted while the agent speaks or thinks is that movement, struck through. */
    private fun pick(state: RhoOrbWork, muted: Boolean) = if (muted && state == RhoOrbWork.Listening) RhoOrbWork.Muted else state

    fun set(state: RhoOrbWork, tools: Int, muted: Boolean) {
        if (tools != this.tools) lit = 1.0
        this.tools = tools
        this.muted = muted
        val was = this.state
        this.state = pick(state, muted)
        if (this.state != was) since = 0.0
    }

    /** A finger touched it: the balls run faster for a moment. */
    fun poke() {
        pushed = 1.0
    }

    fun step(passed: Double) {
        val to = state.move
        val near = 1 - exp(-passed * 7)
        still = false
        time += passed
        since += passed
        lit = max(0.0, lit - passed * 1.6)
        now.near(to, near)
        turned += now.turn * passed
        pushed *= exp(-passed * 1.4)
        round += (now.speed + pushed * .9) * passed
        if (to.speed == 0.0) round += (ceil(round - .02) - round) * near * .6 // where the balls come to rest
        rippled += now.wave * passed * 1.1
        loud += ((level ?: .5).coerceIn(0.0, 1.0) - loud) * (1 - exp(-passed * 14))
        slash += ((if (struck) 1.0 else 0.0) - slash) * (1 - exp(-passed * 12))
    }

    /** Animations off: the picture that says this state while nothing moves. */
    fun rest() {
        now.near(state.move, 1.0)
        round = 0.0
        still = true
        loud = .5
        slash = if (struck) 1.0 else 0.0
    }

    private class Ball(val i: Int, val front: Boolean, val x: Double, val y: Double, val depth: Double)

    /**
     * What to draw at size [s], in dp from the top left. [sharp] = pixels to a dp. [lift] = how much a finger or a wave
     * swells the dots at a place, in dp from the middle (0 = not at all).
     */
    fun scene(s: Double, sharp: Double, lift: ((Double, Double) -> Double)? = null): List<RhoOrbMark> {
        val out = ArrayList<RhoOrbMark>(256)
        val side = whole(s * sharp)
        // A screen under 2 pixels to a dp has its own drawing: dots on whole pixels, larger balls.
        val plain = sharp < 2
        val grid = if (side <= 26) 3.0 else if (side <= 40) 4.0 else 5.0
        val drawn = DOTS.first { s <= it.upTo }
        val count = if (plain) (if (side < 30) 2 else 3) else drawn.balls
        // Beside a line of words there is room for few dots, so there they are small and many, and light and shadow are laid
        // on thicker than on the big orb: that is what makes a ball of it and not a patch.
        val small = !plain && drawn.across == 0
        val big = if (small) .335 else .315
        val lines = if (plain) max(4, whole(side * .62 / grid).toInt()) else if (small) max(7, whole(side * big * 2 / 5).toInt()) else drawn.across
        val across = lines.toDouble()
        val middle = s / 2
        val over = if (still) 9.0 else since
        val ball = if (plain) (side * .075 + (if (side < 37) 1.15 else .8)) / sharp else if (small) s * .085 else s * .062 + .45
        val out1 = max(0.0, now.wave) * (if (still) 0.0 else loud)
        val in1 = max(0.0, -now.wave) * (if (still) 0.0 else loud)
        val shrinks = if (state == RhoOrbWork.Interrupted && over < .4) sin(over / .4 * PI) else 0.0
        val breath = (if (still) 0.0 else now.breath * sin(time * TURN * .8)) + .8 * out1 - 1.3 * shrinks
        val radius = if (plain) across * grid / 2 / sharp else s * big * (1 + .13 * breath)
        val pitch = radius * 2 / across
        val falls = if (state == RhoOrbWork.Done) ease(over / .5) else 0.0
        val gone = if (state == RhoOrbWork.Done) ease((over - .3) / .3) else 0.0
        val orbit = now.orbit + .12 * out1
        val wide = (middle - ball * (if (small) 1.1 else 1.35)) * orbit * (1 - falls)
        val deep = s * .17 * orbit * (1 - falls)
        fun dot(x: Double, y: Double, r: Double, tone: RhoOrbTone, alpha: Double) {
            if (r > 0) out += RhoOrbMark.Dot(x, y, r, tone, alpha)
        }

        val balls = List(count) { i ->
            val angle = round * TURN + i * TURN / count
            val x = cos(angle) * wide
            val y = sin(angle) * deep
            Ball(i, sin(angle) >= 0, middle + x * cos(TILT) - y * sin(TILT), middle + x * sin(TILT) + y * cos(TILT), sin(angle))
        }
        val glows = if (state == RhoOrbWork.Waiting) 0 else if (state == RhoOrbWork.Tool && tools > 0) tools % count else -1
        val quiet = state == RhoOrbWork.Failed || state == RhoOrbWork.Muted
        fun paint(b: Ball) {
            if (state == RhoOrbWork.Failed && b.i == 0) return
            var r = ball * (1 + .14 * b.depth) * (1 - gone) * (1 - .5 * now.scan) * (1 + .3 * in1)
            if (b.i == glows) {
                val beat = if (state != RhoOrbWork.Waiting) max(.35, lit) else if (still) 1.0 else .5 - .5 * cos(time * TURN * .3)
                dot(b.x, b.y, r * (1.2 + .75 * beat), RhoOrbTone.ball, .3)
                r *= 1 + .22 * beat
            } else if (b.front) {
                dot(b.x, b.y, r + max(if (plain) 1 / sharp else .7, s * .025), RhoOrbTone.cut, 1.0)
            }
            val alpha = if (quiet) .5 else (if (b.i == glows || glows < 0) 1.0 else .55) * (1 - .5 * now.scan)
            dot(b.x, b.y, r, if (quiet) RhoOrbTone.ink else RhoOrbTone.ball, alpha)
        }

        balls.filter { !it.front }.forEach(::paint)
        if (gone < 1) {
            if (state != RhoOrbWork.Waiting && state != RhoOrbWork.Failed) dot(middle, middle, radius * (1 - gone), RhoOrbTone.cut, 1.0)
            var line = if (still) 0.0 else -cos(time * TURN * .55)
            if (plain) line = (whole((middle + line * radius) * sharp) / sharp - middle) / radius
            val shades = List(4) { ArrayList<DoubleArray>() }
            val waves = abs(now.wave) * (if (still) .6 else .35 + .65 * loud)
            val start = whole((side - across * grid + 1) / 2)
            for (row in 0 until lines) for (column in 0 until lines) {
                val x = (column + .5) / across * 2 - 1
                val y = (row + .5) / across * 2 - 1
                val far = x * x + y * y
                if (far > (if (plain) 1.1 else 1.02)) continue
                val deepness = sqrt(max(0.0, 1 - far))
                val sun = max(0.0, -.5 * x - .6 * y + .62 * deepness)
                val band = .5 + .5 * cos(atan2(x, deepness + .15) * 2 - turned * TURN)
                val real = light(time, (x + 1) / 2, (y + 1) / 2)
                var size = if (small) .14 + .31 * min(1.0, sun).pow(.8) + (.1 * band + .14 * real) * (.3 + sun) else .25 + .13 * sun + .13 * band + .2 * real
                if (now.scan > .01) size = size * (1 - .35 * now.scan) + .3 * now.scan * max(0.0, 1 - abs(y - line) * 2.6)
                if (waves > .01) size = size * (1 - .45 * waves) + .34 * waves * (.5 + .5 * cos(TURN * (sqrt(far) * 1.15 - rippled)))
                if (lift != null) size = max(.08, size + .3 * lift(x * radius, y * radius))
                if (plain) {
                    val alpha = min(1.0, (size * 1.8 + .12) * (1 + .35 * breath)) * now.ink * (1 - gone)
                    out += RhoOrbMark.Pixel(start + column * grid, start + row * grid, grid - 1, alpha)
                } else {
                    shades[min(3, (sun * 4).toInt())] += doubleArrayOf(middle + x * radius, middle + y * radius, min(.5, size) * pitch * (1 - gone))
                }
            }
            shades.forEachIndexed { i, dots -> dots.forEach { dot(it[0], it[1], it[2], RhoOrbTone.ink, now.ink * (if (small) .45 + .55 * i / 3 else .72 + .28 * i / 3)) } }
            if (now.scan > .01) {
                val reach = radius * 1.28
                val y = middle + line * radius
                val width = if (plain) max(2.0, whole(side * .05)) / sharp else max(1.2, s * .05)
                out += RhoOrbMark.Line(listOf(middle - reach, y, middle + reach, y), width, RhoOrbTone.ball, now.scan)
            }
        }
        balls.filter { it.front }.forEach(::paint)

        if (state == RhoOrbWork.Failed) { // one ball falls, bounces once and stays down
            val from = balls[0]
            val floor = s - ball * 1.2 - .3
            val drop = min(1.0, over / .42)
            val up = if (over > .42 && over < .82) sin((over - .42) / .4 * PI) * s * .13 else 0.0
            dot(from.x, from.y + (floor - from.y) * drop * drop - up, ball * 1.15, RhoOrbTone.ball, 1.0)
        }
        if (state == RhoOrbWork.Done && over > .55) {
            val ax = middle - .24 * s
            val ay = middle + .02 * s
            val bx = middle - .07 * s
            val by = middle + .19 * s
            val way = ease((over - .55) / .22) * 1.55
            val one = min(1.0, way / .55)
            val two = max(0.0, way - .55)
            val points = mutableListOf(ax, ay, ax + (bx - ax) * one, ay + (by - ay) * one)
            if (two > 0) points += listOf(bx + (middle + .27 * s - bx) * two, by + (middle - .19 * s - by) * two)
            out += RhoOrbMark.Line(points, max(1.8, s * .095), RhoOrbTone.ball, 1.0)
        }
        if (slash > .02) { // the microphone is off
            val from = middle - .33 * s
            val to = middle + (-.33 + .66 * slash) * s
            val width = max(if (plain) 2 / sharp else 1.5, min(s * .06, 2 + s * .025))
            out += RhoOrbMark.Line(listOf(from, from, to, to), width * 2.4, RhoOrbTone.cut, 1.0)
            out += RhoOrbMark.Line(listOf(from, from, to, to), width, RhoOrbTone.ink, 1.0)
        }
        return out
    }

    private class Drawn(val upTo: Double, val across: Int, val balls: Int)

    private companion object {
        const val TURN = PI * 2
        const val TILT = -.38
        val DOTS = listOf(
            Drawn(22.0, 0, 2), Drawn(48.0, 0, 3), Drawn(64.0, 13, 3), Drawn(110.0, 17, 3),
            Drawn(160.0, 23, 3), Drawn(Double.POSITIVE_INFINITY, 31, 3),
        )
        val LIGHTS = RhoOrbSmall.FRAMES.map { frame -> IntArray(frame.length) { frame[it].digitToInt(16) } }

        fun whole(x: Double) = floor(x + .5)

        fun ease(x: Double): Double {
            val t = x.coerceIn(0.0, 1.0)
            return t * t * (3 - 2 * t)
        }

        /** The real orb's brightness at a place (0 to 1), between two frames. */
        fun light(time: Double, x: Double, y: Double): Double {
            val side = RhoOrbSmall.SIDE
            val at = min(side - 1, (y * side).toInt()) * side + min(side - 1, (x * side).toInt())
            val f = time * RhoOrbSmall.FPS
            val a = f.toInt() % LIGHTS.size
            val part = f - floor(f)
            return (LIGHTS[a][at] * (1 - part) + LIGHTS[(a + 1) % LIGHTS.size][at] * part) / 15
        }
    }
}
