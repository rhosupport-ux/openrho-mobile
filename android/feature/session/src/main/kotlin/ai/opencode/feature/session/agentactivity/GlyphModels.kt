package ai.opencode.feature.session.agentactivity

import ai.opencode.core.tuning.AnimationTimeScale
import ai.opencode.feature.session.ShellOutputMeter
import kotlin.math.max
import kotlin.math.min

// The glyphs' per-frame simulations: plain objects stepped from the glyph view's frame loop, kept
// across recompositions and remounts.

/**
 * Visual state outlives a mounted glyph, not a reducer or its effects. A returning session
 * resumes its held phase instead of drawing a new seed. Main thread only. Keeps the 64 most
 * recently used.
 */
open class GlyphModelCache<Model>(private val make: () -> Model) {
    private val models = HashMap<String, Model>()
    private val order = ArrayDeque<String>()

    fun model(key: String): Model {
        val model = models[key] ?: make()
        models[key] = model
        if (order.lastOrNull() != key) {
            order.remove(key)
            order.addLast(key)
        }
        while (order.size > 64) models.remove(order.removeFirst())
        return model
    }
}

/** The glyph's motion outlives a mounted view: a list row reused, or the capsule swapped for the panel, picks up where it was. */
object ShellGlyphModels : GlyphModelCache<ShellGlyphModel>(::ShellGlyphModel)

/**
 * One shell glyph's simulation, stepped at a fixed rate from the meter's reading: the measured
 * byte rate becomes Poisson chunks, each an impulse.
 */
class ShellGlyphModel(internal var meter: ShellOutputMeter = ShellOutputMeter.shared) {
    private var glyph: ShellPromptGlyph? = null
    private val feed = ShellOutputFeed()
    private var reduceMotion = false
    private var last: Double? = null
    private var pending = 0.0
    private var field: GyroField? = null

    val isLapping: Boolean get() = glyph?.isLapping == true

    /** Still, with nothing coming to move it: stepping on would draw the same field until the shells' output grows. */
    fun isResting(now: Double, shellIDs: List<String>): Boolean {
        val glyph = glyph ?: return false
        if (glyph.state != ShellPromptGlyph.State.idle || !glyph.isResting) return false
        return meter.reading(shellIDs, now).isQuiet
    }

    fun advance(now: Double, shellIDs: List<String>, reduceMotion: Boolean): GyroField {
        val reading = meter.reading(shellIDs, now)
        val state = if (reading.isOutput) ShellPromptGlyph.State.output else ShellPromptGlyph.State.idle
        if (glyph == null || reduceMotion != this.reduceMotion) {
            // First sight: the state as it stands, settled, never an entrance.
            glyph = ShellPromptGlyph(state, reduceMotion = reduceMotion)
            this.reduceMotion = reduceMotion
            last = now
            field = null
        }
        val glyph = glyph ?: return GyroField.empty()
        if (glyph.state != state) glyph.set(state)
        // Resuming from a pause steps on from the held pose, at most 1/30 s.
        val rawStep = min(1.0 / 30, max(0.0, now - (last ?: now)))
        pending += AnimationTimeScale.shared.scaledDelta(rawStep)
        last = now
        val rate = ShellOutputFeed.chunkRate(reading.bytesPerSecond)
        var steppedTime = 0.0
        while (pending >= STEP) {
            pending -= STEP
            steppedTime += STEP
            if (!reduceMotion) for (w in feed.chunks(rate, STEP)) glyph.event(w)
            glyph.step(STEP)
        }
        if (steppedTime > 0 || field == null) field = glyph.fill(GyroCell.seven, max(steppedTime, 1.0 / 120))
        return field ?: GyroField.empty()
    }

    companion object {
        const val STEP = 1.0 / 120
    }
}

/** The side-question glyph's motion outlives a mounted view, as the shell glyph's does. */
object SideQuestionMarkModels : GlyphModelCache<SideQuestionMarkModel>(::SideQuestionMarkModel)

/** One side-question glyph's simulation, stepped from its view's frame loop. */
class SideQuestionMarkModel {
    private var mark: SideQuestionMark? = null
    private var reduceMotion = false
    private var last: Double? = null

    /** Still until the look changes. */
    val isResting: Boolean get() = mark?.isResting == true

    /** [settled] shows a new look as it stands, without its arrival. */
    fun advance(now: Double, look: SideQuestionMark.Look, reduceMotion: Boolean, settled: Boolean = false): GyroField {
        var mark = mark
        if (mark == null || reduceMotion != this.reduceMotion) {
            mark = SideQuestionMark(look, reduceMotion = reduceMotion)
            this.mark = mark
            this.reduceMotion = reduceMotion
            last = now
        }
        if (mark.look != look) mark.set(look, immediate = settled)
        val dt = AnimationTimeScale.shared.scaledDelta(min(1.0 / 30, max(0.0, now - (last ?: now))))
        last = now
        mark.step(dt)
        return mark.fill(GyroCell.seven, dt)
    }
}

/** The goal glyph's motion outlives a mounted view, as the shell glyph's does. */
object GoalGlyphModels : GlyphModelCache<GoalGlyphModel>(::GoalGlyphModel)

/** One goal glyph's simulation, stepped from its view's frame loop. */
class GoalGlyphModel {
    private var glyph: GoalTargetGlyph? = null
    private var reduceMotion = false
    private var last: Double? = null

    /** Still until the goal's state changes. */
    val isResting: Boolean get() = glyph?.isResting == true

    /** [settled] shows a new state as it stands, without its arrival. */
    fun advance(now: Double, state: GoalTargetGlyph.State, reduceMotion: Boolean, settled: Boolean = false): GyroField {
        var glyph = glyph
        if (glyph == null || reduceMotion != this.reduceMotion) {
            glyph = GoalTargetGlyph(state, reduceMotion = reduceMotion)
            this.glyph = glyph
            this.reduceMotion = reduceMotion
            last = now
        }
        if (glyph.state != state) glyph.set(state, immediate = settled)
        // Resuming from a pause steps on from the held pose, at most 1/30 s.
        val dt = AnimationTimeScale.shared.scaledDelta(min(1.0 / 30, max(0.0, now - (last ?: now))))
        last = now
        glyph.step(dt)
        return glyph.fill(GyroCell.seven, dt)
    }
}
