// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.core.sharing.shared
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.SFSymbol
import ai.opencode.server.terminals.TerminalConnection
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Typeface
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.content.res.ResourcesCompat
import androidx.core.net.toUri
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.withTimeoutOrNull
import org.connectbot.terminal.Terminal
import org.connectbot.terminal.VTermKey
import kotlin.math.abs
import kotlin.math.roundToInt
import ai.opencode.core.R as CoreR

/**
 * The shell itself: the library's terminal on the whole screen, black, with a row of the keys a phone's keyboard lacks.
 * A swipe sideways goes to the next one, Back goes to the list.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ShellView(shell: TerminalsFeature.Shell, onSwipe: (Int) -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    val clipboard = remember(context) { context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager }
    val session = remember(shell.id, shell.terminal.id) {
        ShellSession(shell.server, shell.terminal.id.orEmpty()) { clipboard.setPrimaryClip(ClipData.newPlainText("", it)) }
    }
    val typeface = remember(context) { ResourcesCompat.getFont(context, CoreR.font.openmono_regular) ?: Typeface.MONOSPACE }
    var letters by remember { mutableIntStateOf(shared(TerminalsSharedKeys.letterSize).value) }
    val line by session.connection.line.collectAsStateWithLifecycle()
    val paste = { clipboard.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString()?.let(session.emulator::pasteText); Unit }
    LaunchedEffect(session) {
        try {
            session.run()
            // Over, its last screen stays to read.
            awaitCancellation()
        } finally {
            session.emulator.close()
        }
    }
    BackHandler(onBack = onClose)
    Column(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            .windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets.ime)),
    ) {
        Box(Modifier.weight(1f).fillMaxWidth().swipingSideways(onSwipe).pinching({ letters }, { letters = it }) { shared(TerminalsSharedKeys.letterSize).set(letters) }) {
            Terminal(
                terminalEmulator = session.emulator,
                modifier = Modifier.fillMaxSize().testTag("terminal"),
                typeface = typeface,
                initialFontSize = letters.sp,
                keyboardEnabled = line !is TerminalConnection.Line.Over,
                forcedSize = session.foreignSize?.let { it.rows to it.cols },
                modifierManager = session.keys,
                onHyperlinkClick = { url -> open(context, url) },
                onPasteRequest = paste,
            )
            LineWords(line, onClose, Modifier.align(Alignment.BottomCenter))
        }
        if (WindowInsets.isImeVisible) KeyRow(session, paste)
    }
}

private fun open(context: Context, url: String) {
    val uri = url.toUri()
    if (uri.scheme != "https" && uri.scheme != "http") return
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, uri)) }
}

/** Nothing while the line is up. */
@Composable
private fun LineWords(line: TerminalConnection.Line, onClose: () -> Unit, modifier: Modifier) {
    val words = when (line) {
        TerminalConnection.Line.Open -> return
        TerminalConnection.Line.Connecting -> stringResource(R.string.terminals_line_connecting)
        TerminalConnection.Line.Broken -> stringResource(R.string.terminals_line_broken)
        is TerminalConnection.Line.Over -> when (line.reason) {
            TerminalConnection.Reason.Ended -> stringResource(R.string.terminals_line_ended)
            TerminalConnection.Reason.Gone -> stringResource(R.string.terminals_gone)
            TerminalConnection.Reason.NotAllowed -> stringResource(R.string.terminals_not_allowed)
            TerminalConnection.Reason.Unsupported -> stringResource(R.string.terminals_unsupported)
            TerminalConnection.Reason.SignedOut -> stringResource(R.string.terminals_sign_in_failed)
        }
    }
    Row(
        modifier.fillMaxWidth().background(KeyGround).padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(words, style = OpenCodeTextStyles.subheadline, color = Color.White, modifier = Modifier.weight(1f))
        if (line is TerminalConnection.Line.Over) {
            Text(
                stringResource(CoreR.string.common_close),
                style = OpenCodeTextStyles.subheadline,
                color = KeyHeld,
                modifier = Modifier.clickable(role = Role.Button, onClick = onClose).padding(8.dp),
            )
        }
    }
}

private val KeyGround = Color(0xFF1C1C1E)
private val KeyHeld = Color(0xFFB7A6FF)

@Composable
private fun KeyRow(session: ShellSession, paste: () -> Unit) {
    val view = LocalView.current
    fun press(key: Int) {
        session.emulator.dispatchKey(session.keys.bits, key)
        session.keys.clearTransients()
    }
    fun type(text: Char) {
        session.emulator.dispatchCharacter(session.keys.bits, text.code)
        session.keys.clearTransients()
    }
    Row(Modifier.fillMaxWidth().height(46.dp).background(KeyGround).testTag("terminal-keys"), verticalAlignment = Alignment.CenterVertically) {
        // Up to the arrows on most phones, and the edge of the next key says there is more.
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically) {
            Key("esc", stringResource(R.string.terminals_key_escape)) { press(VTermKey.ESCAPE) }
            StickyKey("ctrl", stringResource(R.string.terminals_key_control), session.keys.ctrl, session.keys::tapCtrl)
            StickyKey("alt", stringResource(R.string.terminals_key_alt), session.keys.alt, session.keys::tapAlt)
            Key("tab", stringResource(R.string.terminals_key_tab)) { press(VTermKey.TAB) }
            Key("←", stringResource(R.string.terminals_key_left), repeats = true) { press(VTermKey.LEFT) }
            Key("↓", stringResource(R.string.terminals_key_down), repeats = true) { press(VTermKey.DOWN) }
            Key("↑", stringResource(R.string.terminals_key_up), repeats = true) { press(VTermKey.UP) }
            Key("→", stringResource(R.string.terminals_key_right), repeats = true) { press(VTermKey.RIGHT) }
            SymbolKey(SFSymbol.Clipboard, stringResource(R.string.terminals_key_paste), paste)
            for (sign in "/|-~") Key(sign.toString(), sign.toString()) { type(sign) }
        }
        SymbolKey(SFSymbol.KeyboardChevronCompactDown, stringResource(R.string.terminals_key_hide)) {
            // Asked of the window: the terminal's text field is the library's own, which Compose's keyboard control doesn't reach.
            (view.parent as? DialogWindowProvider)?.window?.let { WindowCompat.getInsetsController(it, it.decorView).hide(WindowInsetsCompat.Type.ime()) }
        }
    }
}

@Composable
private fun Key(label: String, name: String, repeats: Boolean = false, action: () -> Unit) {
    val current by rememberUpdatedState(action)
    val press = if (!repeats) Modifier.clickable(role = Role.Button) { current() } else Modifier.pointerInput(Unit) {
        // Held, it goes on, as on a real keyboard.
        awaitEachGesture {
            awaitFirstDown()
            current()
            var wait = 400L
            while (true) {
                val next = withTimeoutOrNull(wait) { awaitPointerEvent() }
                if (next == null) {
                    current()
                    wait = 60L
                } else if (next.changes.none { it.pressed } || next.changes.any { it.isConsumed }) {
                    break
                }
            }
        }
    }
    Box(Modifier.widthIn(min = 44.dp).fillMaxHeight().then(press).semantics { contentDescription = name }, contentAlignment = Alignment.Center) {
        Text(label, style = OpenCodeTextStyles.subheadline, color = Color.White, modifier = Modifier.padding(horizontal = 8.dp))
    }
}

@Composable
private fun StickyKey(label: String, name: String, hold: StickyKeys.Hold, onTap: () -> Unit) {
    Box(
        Modifier
            .widthIn(min = 44.dp)
            .fillMaxHeight()
            .background(if (hold == StickyKeys.Hold.Held) KeyHeld else Color.Transparent)
            .clickable(role = Role.Button, onClick = onTap)
            .semantics {
                contentDescription = name
                selected = hold != StickyKeys.Hold.Off
            },
        contentAlignment = Alignment.Center,
    ) {
        val color = when (hold) {
            StickyKeys.Hold.Off -> Color.White
            StickyKeys.Hold.Once -> KeyHeld
            StickyKeys.Hold.Held -> Color.Black
        }
        Text(label, style = OpenCodeTextStyles.subheadline, color = color, modifier = Modifier.padding(horizontal = 8.dp))
    }
}

@Composable
private fun SymbolKey(symbol: SFSymbol, name: String, onTap: () -> Unit) {
    Box(
        Modifier.widthIn(min = 44.dp).fillMaxHeight().clickable(role = Role.Button, onClick = onTap).semantics { contentDescription = name },
        contentAlignment = Alignment.Center,
    ) {
        OpenCodeIcon(symbol, contentDescription = null, tint = Color.White, size = 20.dp)
    }
}

/** Two fingers set the size of the letters, and it stays. The library's own pinch only holds a glass over them until it is let go. */
internal fun Modifier.pinching(size: () -> Int, onSize: (Int) -> Unit, onDone: () -> Unit): Modifier = pointerInput(Unit) {
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        var from: Int? = null
        var zoom = 1f
        while (true) {
            val event = awaitPointerEvent(PointerEventPass.Initial)
            if (event.changes.none { it.pressed }) break
            if (from == null && event.changes.count { it.pressed } > 1) from = size()
            // The finger that stays longer is no tap for the terminal either.
            val start = from ?: continue
            zoom *= event.calculateZoom()
            event.changes.forEach { it.consume() }
            val next = (start * zoom).roundToInt().coerceIn(LETTER_SIZES)
            if (next != size()) onSize(next)
        }
        if (from != null) onDone()
    }
}

private val LETTER_SIZES = 6..32

/** One quick finger, clearly sideways; everything else stays the terminal's. */
private fun Modifier.swipingSideways(onSwipe: (Int) -> Unit): Modifier = pointerInput(onSwipe) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        while (true) {
            val event = awaitPointerEvent(PointerEventPass.Initial)
            val finger = event.changes.singleOrNull() ?: break
            if (finger.uptimeMillis - down.uptimeMillis > 350) break
            val moved = finger.position - down.position
            if (abs(moved.x) > 96.dp.toPx() && abs(moved.x) > abs(moved.y) * 3) {
                event.changes.forEach { it.consume() }
                onSwipe(if (moved.x < 0) 1 else -1)
                break
            }
            if (!finger.pressed) break
        }
    }
}
