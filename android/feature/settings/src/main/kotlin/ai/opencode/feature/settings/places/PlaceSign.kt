package ai.opencode.feature.settings.places

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** The hand-drawn signs of places and tools: `shared/place-signs/place-signs.json`, taken from the approved drawing. */
@Serializable
private data class Drawn(val box: List<Float>, val d: String)

private var signs: Map<String, Drawn>? = null

@Composable
fun PlaceSign(name: String, size: Dp, color: Color, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val all by produceState(signs, context) {
        if (value == null) value = withContext(Dispatchers.IO) {
            runCatching {
                Json.decodeFromString<Map<String, Drawn>>(context.assets.open("place-signs/place-signs.json").use { it.readBytes().decodeToString() })
            }.getOrNull()?.also { signs = it }
        }
    }
    val drawn = all?.get(name)
    val path: Path? = remember(drawn) { drawn?.let { PathParser().parsePathString(it.d).toPath() } }
    Canvas(modifier.size(size)) {
        if (drawn == null || path == null) return@Canvas
        val (left, top, width, height) = drawn.box
        scale(this.size.width / width, this.size.height / height, pivot = androidx.compose.ui.geometry.Offset.Zero) {
            translate(-left, -top) { drawPath(path, color) }
        }
    }
}
