package ai.opencode.feature.settings.places

import ai.opencode.core.ui.inkEdge
import ai.opencode.core.ui.chosenPaint
import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.sharing.shared
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.start.StartFeature.Tab
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

/** Chat, Rho, Code, what he pinned, and Everything: the bar at the bottom of every place. */
@Composable
fun PlacesBar(tab: Tab, onPick: (Tab) -> Unit, onPinned: (Tile) -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    val pins by remember { shared(BarPins.key).flow }.collectAsState()
    Row(
        modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 12.dp, vertical = 6.dp)
            .clip(CircleShape).background(colors.canvas).border(BorderStroke(1.dp, colors.border), CircleShape)
            .padding(4.dp).selectableGroup(),
        horizontalArrangement = Arrangement.SpaceEvenly,
    ) {
        Place(stringResource(R.string.settings_places_chat), tab == Tab.Chat, { onPick(Tab.Chat) }) { PlaceSign("p-rooms", 22.dp, it) }
        Place("Rho", tab == Tab.Rho, { onPick(Tab.Rho) }) { RhoOrb(24.dp) }
        Place(stringResource(R.string.settings_places_code), tab == Tab.Code, { onPick(Tab.Code) }) { PlaceSign("p-window", 22.dp, it) }
        for (id in pins) {
            val tile = tiles.firstOrNull { it.id == id } ?: continue
            Place(tile.words(), false, { onPinned(tile) }) { PlaceSign(tile.sign, 22.dp, it) }
        }
        val open = tab == Tab.Everything
        Place(stringResource(R.string.settings_places_everything), open, { onPick(Tab.Everything) }) {
            if (open) OpenCodeIcon(SFSymbol.ChevronDown, contentDescription = null, size = 20.dp, tint = it)
            else PlaceSign("p-folder", 22.dp, it)
        }
    }
}

@Composable
private fun androidx.compose.foundation.layout.RowScope.Place(
    name: String,
    here: Boolean,
    onPick: () -> Unit,
    sign: @Composable (Color) -> Unit,
) {
    val colors = OpenCodeTheme.colors
    val paint = chosenPaint()
    val ink = if (here) paint.letters else colors.secondaryText
    Column(
        Modifier.weight(1f).heightIn(min = 48.dp).clip(CircleShape).background(if (here) paint.fill else Color.Transparent)
            .then(if (here) Modifier.inkEdge(CircleShape, chosen = true) else Modifier)
            .selectable(here, role = Role.Tab, onClick = onPick).padding(vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(1.dp, Alignment.CenterVertically),
    ) {
        Box(Modifier.size(24.dp), contentAlignment = Alignment.Center) { sign(ink) }
        Text(name, ink, here)
    }
}

@Composable
private fun Text(name: String, ink: Color, here: Boolean) = androidx.compose.material3.Text(
    name, style = OpenCodeTextStyles.footnote, maxLines = 1, overflow = TextOverflow.Ellipsis, color = ink,
    fontWeight = if (here) FontWeight.SemiBold else FontWeight.Normal,
)

@Composable
fun Tile.words(): String = if (title != 0) stringResource(title) else name

/** Rho: a ball of dots with two blue balls going round it. Rho's balls stay blue. */
@Composable
fun RhoOrb(size: Dp, modifier: Modifier = Modifier) {
    val dots = OpenCodeTheme.colors.text
    val blue = if (OpenCodeTheme.colors.canvas.luminance() < 0.5f) Color(0xFF6FC4FF) else Color(0xFF1F6BFF)
    val still = rememberReduceMotion()
    val turn = if (still) 0.6f else {
        val moving = rememberInfiniteTransition(label = "rho")
        val value by moving.animateFloat(0f, (2 * PI).toFloat(), infiniteRepeatable(tween(9000, easing = LinearEasing), RepeatMode.Restart), label = "turn")
        value
    }
    Canvas(modifier.size(size)) {
        val middle = Offset(this.size.width / 2, this.size.height / 2)
        val radius = this.size.width * 0.34f
        val step = radius / 3.2f
        for (row in -3..3) for (column in -3..3) {
            val x = column * step
            val y = row * step
            val from = sqrt(x * x + y * y)
            if (from > radius) continue
            val depth = sqrt(1f - (from / radius) * (from / radius))
            drawCircle(dots, step * (0.16f + 0.24f * depth), middle + Offset(x, y), alpha = 0.3f + 0.7f * depth)
        }
        for (ball in 0..1) {
            val angle = turn + ball * PI.toFloat() * 1.15f
            val orbit = this.size.width * 0.43f
            drawCircle(blue, this.size.width * 0.085f, middle + Offset(cos(angle) * orbit, sin(angle) * orbit * 0.78f))
        }
    }
}
