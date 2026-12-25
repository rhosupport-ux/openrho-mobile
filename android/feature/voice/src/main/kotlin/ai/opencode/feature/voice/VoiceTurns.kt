package ai.opencode.feature.voice

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Settings › Voice › Takes turns: how a Realtime call knows that the person has finished. The other
 * voice models decide it themselves and take no setting. [pause] (ms) and [loudness] (percent)
 * count in [Mode.simple] only.
 */
@Serializable
data class VoiceTurns(val mode: Mode = Mode.smart, val pause: Int = NORMAL_PAUSE, val loudness: Int = NORMAL_LOUDNESS) {
    @Serializable
    enum class Mode {
        /** A pause ends the turn. */
        @SerialName("simple") simple,

        /** The model hears whether the sentence is finished. */
        @SerialName("smart") smart,
    }

    val isNormal: Boolean get() = pause == NORMAL_PAUSE && loudness == NORMAL_LOUDNESS

    internal fun detection(eagerness: String): RealtimeJSON {
        val how = if (mode == Mode.smart) {
            arrayOf("type" to RealtimeJSONs.string("semantic_vad"), "eagerness" to RealtimeJSONs.string(eagerness))
        } else {
            arrayOf(
                "type" to RealtimeJSONs.string("server_vad"),
                "threshold" to RealtimeJSONs.number(loudness.coerceIn(LOUDNESS) / 100.0),
                "silence_duration_ms" to RealtimeJSONs.number(pause.coerceIn(PAUSE)),
            )
        }
        return RealtimeJSONs.obj(*how, "create_response" to RealtimeJSONs.bool(true), "interrupt_response" to RealtimeJSONs.bool(true))
    }

    companion object {
        const val NORMAL_PAUSE = 600
        const val NORMAL_LOUDNESS = 50
        val PAUSE = 200..2000
        val LOUDNESS = 30..90
    }
}
