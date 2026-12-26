package ai.opencode.core.ui

import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import kotlinx.serialization.Serializable

/** Buttons and chips black or silver, the person's choice. [Auto] is the theme's own: ink by day, silver at night. */
@Serializable
enum class ButtonInk {
    Auto, Silver, Black;

    companion object {
        val key = SharedKey.appStorage("appearance-button-ink", Auto)
    }
}

/** What a filled button or a chosen chip is painted with. */
data class ButtonPaint(val fill: Color, val letters: Color)

/** The chosen paint; [themeFill] and [themeLetters] when he has chosen none. */
@Composable
fun buttonPaint(themeFill: Color = OpenCodeTheme.colors.accent, themeLetters: Color = OpenCodeTheme.colors.canvas): ButtonPaint {
    val ink by remember { shared(ButtonInk.key).flow }.collectAsState()
    return when (ink) {
        ButtonInk.Auto -> ButtonPaint(themeFill, themeLetters)
        ButtonInk.Silver -> ButtonPaint(Color(0xFFC6C8CD), Color(0xFF1D1D1F))
        ButtonInk.Black -> ButtonPaint(Color(0xFF1D1D1F), Color.White)
    }
}
