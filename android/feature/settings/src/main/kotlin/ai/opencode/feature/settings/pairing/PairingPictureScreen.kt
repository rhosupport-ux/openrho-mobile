// OpenRho origin: new file. Pairing as LOCKED 13 has it: a computer and a phone in dots, the blue ball between
// them, the dots turn into the same picture as on the computer, then into the claw.
package ai.opencode.feature.settings.pairing

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.ui.Button
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.settings.R
import ai.opencode.server.PAIRING_PICTURES
import android.content.Context
import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

private const val SIDE = 46
private val BALL = Color(0xFF2F7BFF)

/** One dot of a picture, 0 to 1 across. */
private class Dot(val at: Offset, val colour: Color)

@Serializable
private data class Drawn(val id: String, val dots: String)

@Serializable
private data class Pictures(val pictures: List<Drawn>)

/** `shared/pairing/pictures.json`: three characters a dot, row by row, a hex colour or `...` for none. */
private fun dots(context: Context, id: String): List<Dot> {
    val text = context.assets.open("pairing/pictures.json").use { it.readBytes().decodeToString() }
    val drawn = Json { ignoreUnknownKeys = true }.decodeFromString<Pictures>(text).pictures.firstOrNull { it.id == id } ?: return emptyList()
    return drawn.dots.chunked(3).mapIndexedNotNull { index, hex ->
        val rgb = hex.toIntOrNull(16) ?: return@mapIndexedNotNull null
        val at = Offset((index % SIDE + 0.5f) / SIDE, (index / SIDE + 0.5f) / SIDE)
        Dot(at, Color((rgb shr 8 and 15) * 17, (rgb shr 4 and 15) * 17, (rgb and 15) * 17))
    }
}

/** The claw as places for dots, read off the app's own mark. */
private fun claw(context: Context): List<Offset> {
    val mark = context.getDrawable(ai.opencode.feature.system.R.drawable.ic_openrho_mark) ?: return emptyList()
    val bitmap = Bitmap.createBitmap(SIDE, SIDE, Bitmap.Config.ARGB_8888)
    mark.setBounds(0, 0, SIDE, SIDE)
    mark.draw(android.graphics.Canvas(bitmap))
    return (0 until SIDE * SIDE).filter { android.graphics.Color.alpha(bitmap.getPixel(it % SIDE, it / SIDE)) > 90 }
        .map { Offset((it % SIDE + 0.5f) / SIDE, (it / SIDE + 0.5f) / SIDE) }
}

/** A computer and a phone as outlines, where the dots stand before they gather. */
private val devices: List<Offset> = buildList {
    fun line(x1: Float, y1: Float, x2: Float, y2: Float) {
        val steps = (maxOf(kotlin.math.abs(x2 - x1), kotlin.math.abs(y2 - y1)) / 0.02f).toInt().coerceAtLeast(1)
        for (i in 0..steps) add(Offset(x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps))
    }
    fun box(left: Float, top: Float, right: Float, bottom: Float) {
        line(left, top, right, top)
        line(right, top, right, bottom)
        line(right, bottom, left, bottom)
        line(left, bottom, left, top)
    }
    box(0.06f, 0.14f, 0.60f, 0.50f)
    line(0.02f, 0.55f, 0.64f, 0.55f)
    box(0.70f, 0.48f, 0.94f, 0.90f)
}

/**
 * The whole screen. With [asks] it waits for "Yes, same picture" ([onYes], then [answeredYes]) or [onNo]; without
 * (a computer of the account) it plays through by itself. [onDone] once the claw has stood.
 */
@Composable
fun PairingPictureScreen(picture: Int, asks: Boolean, answeredYes: Boolean, onYes: () -> Unit, onNo: () -> Unit, onDone: () -> Unit) {
    val context = LocalContext.current
    val id = PAIRING_PICTURES.getOrElse(picture) { PAIRING_PICTURES[0] }
    val shape = remember(id) { dots(context, id) }
    val mark = remember { claw(context) }
    val name = stringResource(
        when (id) {
            "castle" -> R.string.settings_pairing_picture_castle
            "frog" -> R.string.settings_pairing_picture_frog
            "lighthouse" -> R.string.settings_pairing_picture_lighthouse
            else -> R.string.settings_pairing_picture_windmill
        },
    )
    val colors = OpenCodeTheme.colors
    val reduceMotion = rememberReduceMotion()
    val fly = remember { Animatable(0f) }
    val gathered = remember { Animatable(0f) }
    val clawed = remember { Animatable(0f) }
    var shown by remember { mutableStateOf(false) }
    val done by rememberUpdatedState(onDone)
    LaunchedEffect(Unit) {
        if (reduceMotion) {
            fly.snapTo(1f)
            gathered.snapTo(1f)
        } else {
            fly.animateTo(1f, tween(1200, easing = FastOutSlowInEasing))
            gathered.animateTo(1f, tween(1600, easing = FastOutSlowInEasing))
        }
        shown = true
    }
    LaunchedEffect(shown, answeredYes) {
        if (!shown || (asks && !answeredYes)) return@LaunchedEffect
        if (!asks) delay(1200)
        if (reduceMotion) clawed.snapTo(1f) else clawed.animateTo(1f, tween(1100, easing = FastOutSlowInEasing))
        delay(800)
        done()
    }
    if (asks && !answeredYes) BackHandler(onBack = onNo)
    Box(
        Modifier.fillMaxSize().background(colors.canvas).pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent() } },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier.widthIn(max = 480.dp).fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
        ) {
            Text(
                stringResource(if (asks) R.string.settings_pairing_same_title else R.string.settings_pairing_account_title),
                style = OpenCodeTextStyles.pageTitle, color = colors.strongText, textAlign = TextAlign.Center,
                modifier = Modifier.semantics { heading() },
            )
            Canvas(Modifier.widthIn(max = 340.dp).fillMaxWidth().aspectRatio(1f).semantics { contentDescription = name }) {
                val radius = size.width / SIDE * 0.48f
                val g = gathered.value
                val c = clawed.value
                shape.forEachIndexed { i, dot ->
                    var at = androidx.compose.ui.geometry.lerp(devices[i % devices.size], dot.at, g)
                    var colour = lerp(colors.strongText, dot.colour, g)
                    if (c > 0f && mark.isNotEmpty()) {
                        at = androidx.compose.ui.geometry.lerp(at, mark[i % mark.size], c)
                        colour = lerp(colour, colors.strongText, c)
                    }
                    drawCircle(colour, radius, Offset(at.x * size.width, at.y * size.height))
                }
                if (g < 1f) {
                    // From the computer to the phone.
                    val t = fly.value
                    val from = Offset(0.33f, 0.32f)
                    val over = Offset(0.82f, 0.18f)
                    val to = Offset(0.82f, 0.69f)
                    val u = 1f - t
                    val ball = Offset(u * u * from.x + 2 * u * t * over.x + t * t * to.x, u * u * from.y + 2 * u * t * over.y + t * t * to.y)
                    drawCircle(BALL.copy(alpha = 1f - g), size.width * 0.035f, Offset(ball.x * size.width, ball.y * size.height))
                }
            }
            Text(name, style = OpenCodeTextStyles.body, fontWeight = FontWeight.SemiBold, color = colors.strongText)
            if (asks) {
                Text(stringResource(R.string.settings_pairing_same_line), style = OpenCodeTextStyles.body, color = colors.secondaryText, textAlign = TextAlign.Center)
                Spacer(Modifier.heightIn(min = 8.dp))
                Button(onClick = onYes, enabled = !answeredYes, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                    Text(stringResource(R.string.settings_pairing_same_yes), fontWeight = FontWeight.SemiBold)
                }
                Button(onClick = onNo, enabled = !answeredYes, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                    Text(stringResource(R.string.settings_pairing_same_no))
                }
            }
        }
    }
}
