package ai.opencode.core.ui

import androidx.compose.ui.graphics.luminance
import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.dp
import kotlinx.serialization.Serializable

/**
 * Every button and chip is black with a white label and a thin silver edge, by day and by night;
 * silver grey with a black label only under the pointer. A person may pick silver in Settings.
 */
@Serializable
enum class ButtonInk {
    Black, Silver;

    companion object {
        // Lazy: making the key asks this class for its serializer, which isn't there while the class is still loading.
        val key by lazy { SharedKey.appStorage("appearance-button-ink", Black) }
    }
}

/** The two inks. Apart from [ButtonInk], whose saved choice must not load with a colour table. */
object Ink {
    val black = Color(0xFF0B0B0F)
    /** The chosen one of a set at night: a dark ground lifted off the black page. */
    val lifted = Color(0xFF2A2A30)
    val silver = Color(0xFFC6C8CD)
    /** The label on silver. */
    val dark = Color(0xFF1D1D1F)
}

/** What a button or chip is painted with. */
data class ButtonPaint(val fill: Color, val letters: Color, val edge: Color)

@Composable
fun buttonPaint(underPointer: Boolean = false): ButtonPaint {
    val ink by remember { shared(ButtonInk.key).flow }.collectAsState()
    return if (underPointer || ink == ButtonInk.Silver) ButtonPaint(Ink.silver, Ink.dark, Ink.silver)
    else ButtonPaint(Ink.black, Color.White, Ink.silver.copy(alpha = 0.7f))
}

/**
 * The chosen one of a set (a tab, a filter, a segment); the others stay light or bare. Black by day; by night the
 * ground lifts so it is seen. It wears the silver edge ([inkEdge] with `chosen`).
 */
@Composable
fun chosenPaint(): ButtonPaint {
    val paint = buttonPaint()
    val night = OpenCodeTheme.colors.canvas.luminance() < 0.5f
    return if (night && paint.fill == Ink.black) paint.copy(fill = Ink.lifted) else paint
}

/** A finger on it or a mouse over it. */
@Composable
fun InteractionSource.underPointer(): Boolean {
    val pressed by collectIsPressedAsState()
    val hovered by collectIsHoveredAsState()
    return pressed || hovered
}

/** The thin silver edge; the chosen one of a set wears it whole and twice as wide. */
fun Modifier.inkEdge(shape: Shape, enabled: Boolean = true, chosen: Boolean = false): Modifier = border(
    if (chosen) 2.dp else 1.dp,
    Ink.silver.copy(alpha = if (!enabled) 0.3f else if (chosen) 1f else 0.55f),
    shape,
)
