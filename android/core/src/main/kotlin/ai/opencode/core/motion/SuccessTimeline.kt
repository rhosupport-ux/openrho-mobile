package ai.opencode.core.motion

import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.PI
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * The house's one "it worked" moment, without its drawing: a circle that forms while something connects, closes when it
 * really did, and gets its check. All times are seconds on one clock the caller reads.
 *
 * The circle moves only with real steps ([step]), never by itself towards a made-up percentage; the tap that started it
 * is the first. A failure leaves it open. After a success it stays long enough to be seen, also when connecting took no
 * time at all ([leavesAt]).
 */
class SuccessTimeline(private val startedAt: Double) {
    /** [circle] and [check] are how much of each is drawn, 0 to 1. */
    data class Frame(val circle: Double, val check: Double, val scale: Double)

    private var from = 0.0
    private var to = 0.0
    private var movedAt = startedAt
    var succeededAt: Double? = null
        private set
    var hasFailed = false
        private set

    /** [done] of [of] steps are behind us, the last of which is the success itself. */
    fun step(done: Int, of: Int, at: Double) {
        if (succeededAt != null || hasFailed || of <= 0) return
        val share = (done.coerceIn(0, of - 1) + 1).toDouble() / (of + 1)
        if (share > to) moveCircle(share, at)
    }

    /** It connected while nobody could see it: the circle stands nearly closed until [succeed], when the app is back. */
    fun hold(at: Double) {
        if (succeededAt == null && !hasFailed && to < HELD) moveCircle(HELD, at)
    }

    fun succeed(at: Double) {
        if (succeededAt != null || hasFailed) return
        moveCircle(1.0, at)
        succeededAt = at
    }

    /** Where the circle is now is where it stops. */
    fun fail(at: Double) {
        if (succeededAt != null || hasFailed) return
        from = circle(at)
        to = from
        hasFailed = true
    }

    fun frame(at: Double, reduceMotion: Boolean = false): Frame {
        val success = succeededAt
        if (reduceMotion) return Frame(if (success != null) 1.0 else to, if (success != null) 1.0 else 0.0, 1.0)
        if (success == null) return Frame(circle(at), 0.0, 1.0)
        val drawn = ((at - success - CLOSE) / CHECK).coerceIn(0.0, 1.0)
        val settled = ((at - success - CLOSE - CHECK) / SETTLE).coerceIn(0.0, 1.0)
        return Frame(circle(at), easeOut(drawn), 1 + LIFT * sin(PI * settled))
    }

    /** When the check is there: the tap on the phone and the confetti belong here. */
    val checkedAt: Double? get() = succeededAt?.let { it + CLOSE }

    /** When the next screen may come by itself; a tap after the success may bring it sooner. */
    val leavesAt: Double? get() = succeededAt?.let { max(startedAt + WHOLE, it + CLOSE + CHECK + STAY) }

    /** Whether anything still moves at [at], so a screen at rest draws no frames. */
    fun moves(at: Double): Boolean =
        at < movedAt + CLOSE || succeededAt?.let { at < it + CLOSE + CHECK + SETTLE } ?: false

    private fun moveCircle(share: Double, at: Double) {
        from = circle(at)
        to = share
        movedAt = at
    }

    private fun circle(at: Double) = from + (to - from) * easeOut(((at - movedAt) / CLOSE).coerceIn(0.0, 1.0))
    private fun easeOut(t: Double) = 1 - (1 - t) * (1 - t) * (1 - t)

    companion object {
        /** One move of the circle; the last one closes it. */
        const val CLOSE = 0.25
        const val HELD = 0.92
        const val CHECK = 0.24
        const val SETTLE = 0.3
        const val LIFT = 0.06
        /** How long the finished check stays, and the least the whole moment takes from the tap on. */
        const val STAY = 1.5
        const val WHOLE = 2.5
    }
}

/**
 * Confetti in the two sizes the house has, each piece a pure function of time. [Fall] is for a first: the first
 * provider, the first connector, the phone paired. [Burst] comes out of the check for every later one. Only for
 * something that really connected, never for a tap or a switch, and never under Reduce Motion.
 */
class Confetti private constructor(val pieces: List<Piece>, val lasts: Double) {
    /** One piece at one moment: its centre, its turn in degrees, how visible it is. */
    data class Place(val x: Double, val y: Double, val turn: Double, val opacity: Double)

    class Piece internal constructor(val color: Int, private val at: (time: Double, width: Double, height: Double) -> Place?) {
        /** Null while it isn't on screen. */
        fun place(time: Double, width: Double, height: Double): Place? = at(time, width, height)
    }

    companion object {
        private const val FALL = 1.6
        private const val POUR = 1.3
        private const val BURST = 0.7

        /**
         * Over the whole window, as on our buy pages (rhobear-design `confetti`): from rest one window's height above
         * the top, so a piece crosses in about 0.47 s; new ones keep coming, and all are gone about 2 s in.
         */
        fun fall(colors: Int, seed: Int, count: Int = 70): Confetti {
            val random = Random(seed)
            val above = FALL * sqrt(0.5)
            val pieces = List(count) { index ->
                val x = random.nextDouble()
                val drift = (random.nextDouble() - 0.5) * 0.1
                val enters = 0.23 + random.nextDouble() * POUR
                val turn = (random.nextDouble() - 0.5) * 720
                Piece(index % colors) { time, width, height ->
                    val t = time - enters + above
                    val fallen = 2 * (t / FALL) * (t / FALL)
                    if (time < enters || fallen > 2.05) null
                    else Place((x + drift * fallen / 2) * width, (fallen - 1) * height, turn * fallen / 2, 1.0)
                }
            }
            return Confetti(pieces, 0.23 + POUR + FALL * (sqrt(1.025) - sqrt(0.5)))
        }

        /** Out of the middle of a square around the check, slowing and fading. */
        fun burst(colors: Int, seed: Int, count: Int = 18): Confetti {
            val random = Random(seed)
            val pieces = List(count) { index ->
                val angle = 2 * PI * (index + random.nextDouble() * 0.6) / count
                val reach = 0.32 + random.nextDouble() * 0.18
                val turn = (random.nextDouble() - 0.5) * 360
                Piece(index % colors) { time, width, height ->
                    val t = time / BURST
                    if (t < 0 || t >= 1) null else {
                        val out = reach * (1 - (1 - t) * (1 - t))
                        Place(
                            x = width / 2 + kotlin.math.cos(angle) * out * width,
                            // A little gravity, so it falls rather than floats.
                            y = height / 2 + (sin(angle) * out + 0.12 * t * t) * height,
                            turn = turn * t,
                            opacity = min(1.0, (1 - t) * 2.5),
                        )
                    }
                }
            }
            return Confetti(pieces, BURST)
        }
    }
}
