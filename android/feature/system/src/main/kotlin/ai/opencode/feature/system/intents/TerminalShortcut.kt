// OpenRho origin: new file.
package ai.opencode.feature.system.intents

import ai.opencode.feature.system.R
import ai.opencode.feature.system.SystemAction
import android.content.Context
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat

/** A Home Screen icon of its own for one terminal. The launcher asks the person before it adds one. */
object TerminalShortcut {
    fun isOffered(context: Context): Boolean = ShortcutManagerCompat.isRequestPinShortcutSupported(context)

    fun pin(context: Context, action: SystemAction, name: String) {
        ShortcutManagerCompat.requestPinShortcut(context, shortcut(context, action, name), null)
    }

    fun shortcut(context: Context, action: SystemAction, name: String): ShortcutInfoCompat {
        val terminal = action.destination as SystemAction.Destination.Terminal
        return ShortcutInfoCompat.Builder(context, "terminal:${terminal.server}:${terminal.key}")
            .setShortLabel(name)
            .setIcon(IconCompat.createWithResource(context, R.mipmap.ic_shortcut_terminal))
            .setIntent(SystemActionActivity.intent(context, action))
            .build()
    }
}
