package ai.opencode.feature.settings.places

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import ai.opencode.core.ui.OpenCodeTheme
import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.PointMode
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import java.io.File
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

/** His own Magic Board: the colour world, the size of its dots, how fast they move, and a picture of his own behind them. */
@Serializable
data class BoardLook(
    val world: String = BoardWorld.Rings.id,
    val bigDots: Boolean = false,
    val pace: BoardPace = BoardPace.Slow,
    val picture: Boolean = false,
    /** Counts the pictures chosen, so a new one is read again. */
    val pictureNumber: Int = 0,
) {
    companion object {
        val key = SharedKey.appStorage("magic-board-look", BoardLook())
        fun picture(filesDir: File) = File(filesDir, "magic-board-picture")
    }
}

@Serializable
enum class BoardPace(val speed: Float) { Fast(2.6f), Slow(1f), Still(0f) }

/** The colour worlds of the drawing: sky and dots, by day and after dark. Colour lives behind the work, never on a button. */
enum class BoardWorld(val id: String, val title: String, val daySky: List<Color>, val dayDots: List<Color>, val nightSky: List<Color>, val nightDots: List<Color>) {
    Rings("rings", "Rings", sky(0xDECCFA, 0xC9DEFA, 0xE8CCEB, 0xFCCCCC), listOf(Color.White), sky(0x1B1742, 0x2B2A5E, 0x321A50, 0x4B2352), sky(0x8B6BB8, 0xC4809C, 0xEAA283)),
    Black("black", "Black", sky(0xF4F4F6, 0xECECEF, 0xF7F7F9, 0xE6E6EA), sky(0xB9BCC4, 0x9A9EA8, 0x6F737C), sky(0x060608, 0x0A0A0D, 0x101014, 0x08080A), sky(0x4A4D55, 0x8F949E, 0xE9EBEF)),
    Sea("sea", "Night sea", sky(0xCFE6EC, 0xBFDDE8, 0xDDEFF0, 0xB5D3E2), sky(0x5D9DB2, 0x3F7F98, 0xFFFFFF), sky(0x03121C, 0x052635, 0x0A3947, 0x041E2C), sky(0x245F75, 0x4FA6B8, 0xB9EEF0)),
    Paper("paper", "Paper", sky(0xF6F0E4, 0xF1E9DA, 0xFAF6EE, 0xEADFCB), sky(0x8C7F69, 0x5F5545, 0xB49F7D), sky(0x17140F, 0x1E1A13, 0x28221A, 0x14110C), sky(0x7A6E59, 0xB9A988, 0xEFE4CC)),
    Dawn("dawn", "Desert dawn", sky(0xF7E1CF, 0xF3D3C0, 0xFBEDDD, 0xEBC2B0), sky(0xC97B5A, 0xE3A57E, 0xFFFFFF), sky(0x1E1014, 0x2E161A, 0x43211F, 0x1A0E16), sky(0x8F4A3E, 0xD98A5E, 0xFFD9A8)),
    Aurora("aurora", "Aurora", sky(0xD9EFE6, 0xCFE3F0, 0xE4F3E6, 0xD9D3EF), sky(0x2E9E7A, 0x5C7FC9, 0xFFFFFF), sky(0x050F16, 0x0A2A2A, 0x113F37, 0x1D1740), sky(0x2BB58A, 0x6FE3B4, 0xA998F0));

    companion object {
        fun of(id: String) = entries.firstOrNull { it.id == id } ?: Rings
    }
}

private fun sky(vararg rgb: Int) = rgb.map { Color(0xFF000000 or it.toLong()) }

@Composable
fun rememberBoardLook(): BoardLook = remember { shared(BoardLook.key).flow }.collectAsState().value

/** Rings of small round dots around a clean middle, on colours that drift. Still under Reduce Motion, or when he asks. */
@Composable
fun MagicBoard(modifier: Modifier = Modifier, look: BoardLook = rememberBoardLook()) {
    val dark = OpenCodeTheme.colors.canvas.luminance() < 0.5f
    val world = BoardWorld.of(look.world)
    val context = LocalContext.current
    val picture by produceState<ImageBitmap?>(null, look.picture, look.pictureNumber) {
        value = if (!look.picture) null else withContext(Dispatchers.IO) { readPicture(BoardLook.picture(context.filesDir)) }
    }
    val speed = if (rememberReduceMotion()) 0f else look.pace.speed
    var time by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(speed) {
        if (speed == 0f) return@LaunchedEffect
        var last = withFrameMillis { it }
        while (true) withFrameMillis { now ->
            // Thirty pictures a second is enough for a drift, and half the work on an old phone.
            if (now - last >= 33) {
                time += (now - last).coerceAtMost(100) / 1000f * speed
                last = now
            }
        }
    }
    val sky = if (dark) world.nightSky else world.daySky
    val dots = if (dark) world.nightDots else world.dayDots
    Box(modifier) {
        val behind = picture
        if (behind != null) Image(behind, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        Canvas(Modifier.fillMaxSize()) {
            if (behind == null) drawRect(Brush.linearGradient(sky, Offset.Zero, Offset(size.width * 0.4f, size.height)))
            val middle = Offset(size.width / 2, size.height * 0.4f)
            val gap = (if (look.bigDots) 12.5f else 8.4f).dp.toPx()
            val dot = (if (look.bigDots) 3.6f else 2.1f).dp.toPx()
            val far = hypot(maxOf(middle.x, size.width - middle.x), maxOf(middle.y, size.height - middle.y))
            var radius = gap * 6
            val inks = dots
            while (radius < far) {
                val count = (2 * PI * radius / gap).toInt()
                val wave = 0.5f + 0.5f * sin(radius / (gap * 1.4f) - time * 1.1f)
                val alpha = ((radius - gap * 5) / (gap * 5)).coerceAtMost(1f) * (0.3f + 0.45f * wave)
                val share = ((radius - gap * 6) / (far - gap * 6)).coerceIn(0f, 1f) * (inks.size - 1)
                val first = share.toInt().coerceAtMost(inks.size - 1)
                val ink = androidx.compose.ui.graphics.lerp(inks[first], inks[(first + 1).coerceAtMost(inks.size - 1)], share - first)
                val turn = time * 0.02f
                val points = List(count) {
                    val angle = it * (2 * PI / count).toFloat() + turn
                    Offset(middle.x + radius * cos(angle), middle.y + radius * sin(angle))
                }
                drawPoints(points, PointMode.Points, ink, strokeWidth = dot, cap = StrokeCap.Round, alpha = alpha.coerceIn(0f, 1f))
                radius += gap
            }
        }
    }
}

/** The picture, at most about 2048 px on its long side. Null when it can't be read. */
private fun readPicture(file: File): ImageBitmap? = runCatching {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(file.path, bounds)
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 2048) sample *= 2
    BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample })?.asImageBitmap()
}.getOrNull()
