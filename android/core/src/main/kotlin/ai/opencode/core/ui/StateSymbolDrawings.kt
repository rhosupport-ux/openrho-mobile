package ai.opencode.core.ui

import android.content.Context
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.vector.PathParser
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.float
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive

/**
 * The hand-drawn state symbols as data: strokes of ink in drawing order, and their movements in
 * numbers. One file for the web, the iPhone and Android (`shared/state-symbols/state-symbols.json`).
 */
@Serializable
data class StateSymbolDrawings(
    val box: Float,
    /** How wide the pen's line uncovers the ink, in the box's units. */
    val reveal: Map<String, Float>,
    /** From which size each cut is drawn. */
    val sizes: Map<String, Float>,
    /** The house colour a symbol brings of its own; the others take the words'. */
    val colour: Map<String, String> = emptyMap(),
    val draw: Draw,
    val press: Press,
    val kinds: Map<String, JsonElement>,
    val symbols: Map<String, Map<String, Drawing>>,
) {
    /** [ink] is the finished, filled outline; [d] the pen's line, along which it appears. */
    @Serializable
    data class Stroke(val d: String, val ink: String, val ms: Float)

    @Serializable
    data class Move(
        val strokes: List<Int>,
        val kind: String,
        val x: Float = 0f,
        val y: Float = 0f,
        val turn: Float = 0f,
        val about: List<Float>? = null,
        val ms: Float,
        val after: Float = 0f,
        val times: Float = 1f,
    )

    /** [hover] is its own small movement, once drawn; [always] lasts for as long as it stands. */
    @Serializable
    data class Drawing(val strokes: List<Stroke>, val hover: List<Move> = emptyList(), val always: List<Move> = emptyList())

    @Serializable
    data class Draw(val gap: Float)

    @Serializable
    data class Press(val scale: Float, val ms: Int)

    /** Where a stroke is: moved in the box's own units, turned in degrees, and how much of it is drawn. */
    data class Pose(val x: Float = 0f, val y: Float = 0f, val turn: Float = 0f, val opacity: Float = 1f, val drawn: Float = 1f)

    /** Three cuts, like a typeface. */
    fun cut(size: Float): String = when {
        size >= (sizes["big"] ?: 40f) -> "big"
        size >= (sizes["middle"] ?: 20f) -> "middle"
        else -> "small"
    }

    fun drawing(name: String, size: Float): Drawing? = symbols[name]?.get(cut(size))

    /** In the box's own units, as the strokes are. */
    fun revealWidth(size: Float): Float = reveal[cut(size)] ?: 4f

    /** When stroke [index] starts to be drawn. */
    fun drawStart(drawing: Drawing, index: Int): Float = drawing.strokes.take(index).fold(0f) { at, it -> at + it.ms + draw.gap }

    /** When the drawing and its own small movement are over. */
    fun arrivalEnd(drawing: Drawing): Float =
        drawStart(drawing, drawing.strokes.size) + (drawing.hover.maxOfOrNull { it.after + it.ms * it.times } ?: 0f)

    /** Stroke [index] at [time] milliseconds; [arrives] draws it first, else it already stands. */
    fun pose(drawing: Drawing, index: Int, time: Float, arrives: Boolean): Pose {
        val drawnBy = if (arrives) drawStart(drawing, drawing.strokes.size) else 0f
        if (time < drawnBy) {
            val start = drawStart(drawing, index)
            return if (time < start) Pose(opacity = 0f, drawn = 0f)
            else Pose(drawn = ease.transform(((time - start) / drawing.strokes[index].ms).coerceIn(0f, 1f)))
        }
        if (arrives) {
            drawing.hover.firstOrNull { index in it.strokes }?.let { move ->
                val at = time - drawnBy - move.after
                if (at >= 0 && at < move.ms * move.times) return pose(move, at % move.ms / move.ms, repeats = false)
            }
        }
        val rest = if (arrives) arrivalEnd(drawing) else 0f
        val move = drawing.always.firstOrNull { index in it.strokes } ?: return Pose()
        val at = time - rest - move.after
        return if (at < 0) Pose() else pose(move, at % move.ms / move.ms, repeats = true)
    }

    private fun pose(move: Move, part: Float, repeats: Boolean): Pose {
        if (move.kind == "redraw") {
            return Pose(
                drawn = ease.transform((part / 0.7f).coerceAtMost(1f)),
                opacity = if (repeats && part > 0.92f) (1f - part) / 0.08f else 1f,
            )
        }
        val rows = (kinds[move.kind] as? JsonArray)?.map { row -> row.jsonArray.map { it.jsonPrimitive.float } }.orEmpty()
        val next = rows.indexOfFirst { it[0] >= part }
        if (rows.isEmpty() || next < 0) return Pose()
        val to = rows[next]
        val from = rows[(next - 1).coerceAtLeast(0)]
        val share = if (to[0] == from[0]) 1f else ease.transform((part - from[0]) / (to[0] - from[0]))
        fun at(column: Int) = from[column] + (to[column] - from[column]) * share
        return Pose(x = at(1) * move.x, y = at(2) * move.y, turn = at(3) * move.turn, opacity = at(4))
    }

    companion object {
        private val ease = CubicBezierEasing(0.4f, 0f, 0.2f, 1f)
        private val json = Json { ignoreUnknownKeys = true }
        private val shared = HashMap<String, StateSymbolDrawings>()
        private val paths = HashMap<String, Path>()

        fun parse(text: String): StateSymbolDrawings = json.decodeFromString(serializer(), text)

        /** Null where the file isn't in the app (a module's own tests): then nothing is drawn. */
        fun shared(context: Context, file: String = "state-symbols"): StateSymbolDrawings? = shared[file] ?: runCatching {
            context.assets.open("$file/$file.json").bufferedReader().use { parse(it.readText()) }
        }.getOrNull()?.also { shared[file] = it }

        /** Main thread only, as everything that draws. */
        fun path(d: String): Path = paths.getOrPut(d) { PathParser().parsePathString(d).toPath() }
    }
}
