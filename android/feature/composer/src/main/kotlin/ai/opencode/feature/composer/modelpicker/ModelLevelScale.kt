package ai.opencode.feature.composer.modelpicker

import ai.opencode.core.strings.localized
import ai.opencode.feature.composer.R
import ai.opencode.server.model.ModelVariant
import ai.opencode.server.model.OpenCodeModel
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.sign

/**
 * The thinking levels a model offers, as the level panel and the meter's slide step through
 * them: its variants lowest to highest. A null level is the model's default: the variant it stands
 * for when the server says which, else a stop of its own, first.
 */
class ModelLevelScale(variants: List<String>, defaultVariant: String? = null) {
    constructor(model: OpenCodeModel) : this(model.variants, model.defaultVariant)

    private val defaultLevel: String? = defaultVariant?.takeIf { it != "default" && it in variants }

    val levels: List<String?> =
        (if (defaultLevel == null) listOf<String?>(null) else emptyList()) + ModelVariant.sorted(variants.filter { it != "default" })

    val count: Int get() = levels.size

    /** A model without variants has only its default: nothing to change. */
    val isAdjustable: Boolean get() = levels.size > 1

    /** The variants alone, for the level bars. */
    val variants: List<String> get() = levels.filterNotNull()

    /** A level's stop; null, `"default"`, or a level the model no longer offers is the default's. */
    fun index(of: String?): Int =
        levels.indexOf(of?.takeIf { it != "default" } ?: defaultLevel).takeIf { it >= 0 } ?: levels.indexOf(defaultLevel).coerceAtLeast(0)

    /** The word for [level]: the default says which level it is, when that's known. */
    fun label(level: String?): String {
        val shown = level?.takeIf { it != "default" } ?: defaultLevel ?: return localized(R.string.composer_model_level_default)
        return ModelVariant.label(shown, variants)
    }

    fun level(at: Int): String? = levels[at.coerceIn(0, levels.size - 1)]

    /** One step up or down, stopping at the ends (TalkBack's adjust action). */
    fun stepped(from: String?, by: Int): String? = level(index(from) + by)

    // Scrub

    /**
     * Holding the meter and sliding: every [step] points (dp) from where the hold began is one
     * level, rounded, kept within the scale.
     */
    fun scrubIndex(from: Int, translation: Double, step: Double = SCRUB_STEP): Int {
        val moved = roundHalfAwayFromZero(translation / step).toInt()
        return (from + moved).coerceIn(0, levels.size - 1)
    }

    override fun equals(other: Any?): Boolean = other is ModelLevelScale && other.levels == levels && other.defaultLevel == defaultLevel
    override fun hashCode(): Int = 31 * levels.hashCode() + defaultLevel.hashCode()
    override fun toString(): String = "ModelLevelScale($levels)"

    companion object {
        /** `ModelLevelScale.scrubStep` (pt → dp). */
        const val SCRUB_STEP: Double = 30.0
    }
}

internal fun roundHalfAwayFromZero(value: Double): Double = sign(value) * floor(abs(value) + 0.5)
