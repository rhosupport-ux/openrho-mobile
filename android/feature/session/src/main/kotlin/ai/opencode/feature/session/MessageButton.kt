// OpenRho origin: new file, the house's message button (rhobear-design parts/message-button).
package ai.opencode.feature.session

import ai.opencode.core.motion.HouseMotion
import ai.opencode.core.ui.SFSymbol
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.res.painterResource

/** One bar of the message button in a box 24 wide: its middle, its size and its angle. */
internal data class MessageBar(val x: Float, val y: Float, val width: Float, val height: Float, val angle: Float)

/**
 * What the message button draws: a phone to talk, an arrow to send, a square to stop. Five bars are the arrow (the middle
 * one is its stem, two on each side its head) and the square (the middle one grows, the others go under it); for the phone
 * they shrink into the middle. The floating call lifts off this button as the same phone.
 */
enum class MessageButtonGlyph(internal val bars: List<MessageBar>) {
    Call(List(5) { MessageBar(12f, 12f, 0f, 0f, 0f) }),
    Send(listOf(MessageBar(8.6f, 8.4f, 2f, 9.6f, 45f), MessageBar(8.6f, 8.4f, 2f, 9.6f, 45f), MessageBar(12f, 12f, 2f, 15f, 0f), MessageBar(15.4f, 8.4f, 2f, 9.6f, -45f), MessageBar(15.4f, 8.4f, 2f, 9.6f, -45f))),
    Stop(listOf(MessageBar(10f, 12f, 2f, 8f, 0f), MessageBar(11f, 12f, 2f, 8f, 0f), MessageBar(12f, 12f, 12f, 12f, 0f), MessageBar(13f, 12f, 2f, 8f, 0f), MessageBar(14f, 12f, 2f, 8f, 0f))),
}

/** The five bars and the phone, moving from the shape they had to [glyph]. With [still] they are simply there. */
@Composable
internal fun MessageButtonBars(glyph: MessageButtonGlyph, color: Color, still: Boolean, modifier: Modifier = Modifier) {
    val bars = glyph.bars.map { bar ->
        MessageBar(moving(bar.x, still), moving(bar.y, still), moving(bar.width, still), moving(bar.height, still), moving(bar.angle, still))
    }
    val phone = moving(if (glyph == MessageButtonGlyph.Call) 1f else 0f, still).coerceAtLeast(0f)
    val phoneIcon = painterResource(SFSymbol.PhoneFill.drawable)
    Canvas(modifier) {
        if (phone > 0f) scale(phone) { with(phoneIcon) { draw(size, alpha = phone.coerceAtMost(1f), colorFilter = ColorFilter.tint(color)) } }
        val unit = size.width / 24f
        for (bar in bars) {
            // The spring runs a little past its end.
            val width = bar.width.coerceAtLeast(0f)
            val height = bar.height.coerceAtLeast(0f)
            rotate(bar.angle, Offset(bar.x * unit, bar.y * unit)) {
                drawRoundRect(
                    color,
                    topLeft = Offset((bar.x - width / 2) * unit, (bar.y - height / 2) * unit),
                    size = Size(width * unit, height * unit),
                    cornerRadius = CornerRadius(minOf(width / 2, 2.5f) * unit),
                )
            }
        }
    }
}

@Composable
private fun moving(target: Float, still: Boolean): Float {
    val value by animateFloatAsState(target, if (still) snap() else HouseMotion.springSoft(), label = "messageButtonBar")
    return value
}
