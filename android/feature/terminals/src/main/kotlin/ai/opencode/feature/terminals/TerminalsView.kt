// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Store
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.core.ui.DialogSystemBars
import ai.opencode.core.ui.OpenCodeFonts
import ai.opencode.core.ui.OpenCodeIconButton
import ai.opencode.core.ui.OpenCodeLargeTopBar
import ai.opencode.core.ui.OpenCodeRadius
import ai.opencode.core.ui.OpenCodeSwitch
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.OpenCodeTopBarBackButton
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.rememberOpenCodeLargeTopBarScrollBehavior
import ai.opencode.feature.terminals.TerminalsFeature.Action
import ai.opencode.feature.terminals.TerminalsFeature.Reach
import ai.opencode.feature.terminals.TerminalsFeature.State
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.terminals.Terminal
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState

/** Terminals over everything, with its own Back. */
@Composable
fun TerminalsPresenter(
    current: OpenCodeServer?,
    saved: List<OpenCodeServer>,
    wanted: TerminalsFeature.Wanted?,
    onTaken: () -> Unit,
    /** Puts one on the Home Screen: its computer, its key, what it is called. */
    onPin: (OpenCodeServer, String, String) -> Unit,
    onClose: () -> Unit,
) {
    val store = remember { Store(State.of(current, saved, shared(TerminalsSharedKeys.ownMachines).value), TerminalsFeature()) }
    val shell by store.observe { it.shell }
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    LaunchedEffect(store) { store.send(Action.Task) }
    LaunchedEffect(wanted) {
        if (wanted != null) {
            store.send(Action.WantedFromOutside(wanted))
            onTaken()
        }
    }
    LaunchedEffect(lifecycle) { store.send(Action.SceneChanged(lifecycle.isAtLeast(Lifecycle.State.STARTED))) }
    DisposableEffect(store) { onDispose { store.send(Action.Disappeared) } }
    Dialog(
        onDismissRequest = { if (store.state.shell != null) store.send(Action.ShellClosed) else onClose() },
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        val open = shell
        if (open == null) {
            DialogSystemBars()
            TerminalsPage(store, onPin, onClose)
        } else {
            LightSignsOnBlack()
            ShellView(open, onSwipe = { store.send(Action.Swiped(it)) }, onClose = { store.send(Action.ShellClosed) })
        }
    }
}

/** The shell is black by day too, so the clock and battery over it are light. */
@Composable
private fun LightSignsOnBlack() {
    val view = LocalView.current
    LaunchedEffect(view) {
        val window = (view.parent as? DialogWindowProvider)?.window ?: return@LaunchedEffect
        WindowCompat.getInsetsController(window, window.decorView).run {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TerminalsPage(store: StoreOf<State, Action>, onPin: (OpenCodeServer, String, String) -> Unit, onClose: () -> Unit) {
    val state by store.observe { it }
    var adds by rememberSaveable { mutableStateOf(false) }
    if (adds && state.lock == TerminalsFeature.Lock.Open) {
        AddMachine(onAdd = { adds = false; store.send(it) }, onClose = { adds = false })
    }
    val grid = rememberLazyGridState()
    val scrollBehavior = rememberOpenCodeLargeTopBarScrollBehavior(grid)
    Scaffold(
        containerColor = OpenCodeTheme.colors.groupedCanvas,
        topBar = {
            OpenCodeLargeTopBar(
                title = stringResource(R.string.terminals_title),
                scrollBehavior = scrollBehavior,
                navigation = { OpenCodeTopBarBackButton(onClick = onClose) },
                containerColor = OpenCodeTheme.colors.groupedCanvas,
            )
        },
    ) { padding ->
        when {
            state.lock != TerminalsFeature.Lock.Open -> Locked(state.lock, Modifier.padding(padding)) { store.send(Action.UnlockTapped) }
            else -> LazyVerticalGrid(
                columns = GridCells.Adaptive(300.dp),
                state = grid,
                contentPadding = PaddingValues(16.dp, padding.calculateTopPadding(), 16.dp, padding.calculateBottomPadding() + 24.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                modifier = Modifier.fillMaxSize().testTag("terminals"),
            ) {
                state.trouble?.let { trouble ->
                    wide("trouble") {
                        Text(trouble, style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.destructive, modifier = Modifier.clickable { store.send(Action.TroubleSeen) })
                    }
                }
                if (state.computers.isEmpty()) wide("none") {
                    Text(stringResource(R.string.terminals_no_computer), style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.secondaryText)
                }
                state.computers.forEach { computer(it, state.opening, onPin, store::send) }
                wide("add") {
                    TextButton(onClick = { adds = true }, Modifier.padding(top = 12.dp).testTag("terminals-add-machine")) { Text(stringResource(R.string.terminals_machine_add)) }
                }
                wide("lock") { AsksForLock { store.send(Action.AsksForLockChanged(it)) } }
            }
        }
    }
}

@Composable
private fun AsksForLock(onChange: (Boolean) -> Unit) {
    val asks by remember { shared(TerminalsSharedKeys.asksForLock).flow }.collectAsState()
    Row(
        Modifier.fillMaxWidth().padding(top = 12.dp).toggleable(asks, role = Role.Switch, onValueChange = onChange).testTag("terminals-ask-for-lock"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(stringResource(R.string.terminals_ask_for_lock), style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.text, modifier = Modifier.weight(1f))
        OpenCodeSwitch(checked = asks, onCheckedChange = null)
    }
}

private fun LazyGridScope.wide(key: String, content: @Composable () -> Unit) = item(key = key, span = { GridItemSpan(maxLineSpan) }) { content() }

private fun LazyGridScope.computer(computer: TerminalsFeature.Computer, opening: String?, onPin: (OpenCodeServer, String, String) -> Unit, send: (Action) -> Unit) {
    wide("head ${computer.id}") {
        Row(Modifier.fillMaxWidth().padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                computer.name,
                style = OpenCodeTextStyles.headline,
                color = OpenCodeTheme.colors.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).semantics { heading() },
            )
            if (computer.reach == Reach.Here) {
                if (opening == computer.id) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                else OpenCodeIconButton(SFSymbol.Plus, contentDescription = stringResource(R.string.terminals_new), onClick = { send(Action.NewTapped(computer.id)) })
            }
            if (computer.server.isOwnMachine && !computer.isBought) MachineMenu { send(Action.MachineRemoved(computer.id)) }
        }
    }
    val words = when (computer.reach) {
        Reach.Waiting -> null
        Reach.Here -> R.string.terminals_empty.takeIf { computer.terminals.isEmpty() && (computer.hasTmux || !computer.server.isOwnMachine) }
        Reach.Off -> R.string.terminals_off
        Reach.NotAllowed -> R.string.terminals_not_allowed
        Reach.Unsupported -> R.string.terminals_unsupported
        Reach.SignInFailed -> R.string.terminals_sign_in_failed
        Reach.LettingIn -> R.string.terminals_server_letting_in
        Reach.NewServer, Reach.ChangedServer, Reach.KeyNotThere, Reach.NotLetIn -> null
    }
    if (computer.reach.waitsForPerson && computer.reach != Reach.LettingIn) wide("door ${computer.id}") { MachineAtTheDoor(computer, send) }
    if (computer.reach == Reach.Here && !computer.hasTmux && computer.server.isOwnMachine) wide("tmux ${computer.id}") {
        Text(stringResource(R.string.terminals_machine_no_tmux), style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.secondaryText)
    }
    if (computer.reach == Reach.Waiting || computer.reach == Reach.LettingIn) wide("wait ${computer.id}") { CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp) }
    if (words != null) wide("words ${computer.id}") {
        Text(stringResource(words), style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.secondaryText)
    }
    items(computer.terminals, key = { "${computer.id} ${it.key}" }) { terminal ->
        val id = TerminalsFeature.Tile(computer.server, terminal).id
        Tile(terminal, isOpening = opening == id, isOld = computer.reach != Reach.Here, onPin = { onPin(computer.server, terminal.key, it) }) { send(Action.TileTapped(id)) }
    }
}

@Composable
private fun MachineMenu(onRemove: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        OpenCodeIconButton(SFSymbol.Ellipsis, contentDescription = stringResource(R.string.terminals_machine_options), onClick = { isOpen = true })
        DropdownMenu(expanded = isOpen, onDismissRequest = { isOpen = false }) {
            DropdownMenuItem(text = { Text(stringResource(R.string.terminals_machine_remove)) }, onClick = {
                isOpen = false
                onRemove()
            })
        }
    }
}

/** What it is called, how it is doing, and the last lines on its screen. */
@Composable
private fun Tile(terminal: Terminal, isOpening: Boolean, isOld: Boolean, onPin: (String) -> Unit, onTap: () -> Unit) {
    val name = terminal.name ?: terminal.tmux?.let { "${it.session}: ${it.window}" } ?: terminal.title.ifBlank { terminal.program }
    val state = terminal.state?.let { stringResource(it.words) }
    val colors = OpenCodeTheme.colors
    val pin = stringResource(R.string.terminals_pin)
    var isHeld by remember { mutableStateOf(false) }
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(OpenCodeRadius.card))
            .background(colors.groupedCard)
            .combinedClickable(enabled = !isOld, role = Role.Button, onLongClickLabel = pin, onLongClick = { isHeld = true }, onClick = onTap)
            .semantics(mergeDescendants = true) { contentDescription = listOfNotNull(name, state).joinToString(", ") }
            .testTag("terminal-tile"),
    ) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(name, style = OpenCodeTextStyles.headline, color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            if (isOpening) {
                CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
            } else if (state != null && !isOld) {
                val needsYou = terminal.state == Terminal.State.NeedsYou
                if (needsYou) Box(Modifier.size(8.dp).background(colors.signal, CircleShape))
                Text(state, style = OpenCodeTextStyles.footnote, color = if (needsYou) colors.text else colors.secondaryText)
            }
        }
        Text(
            terminal.lines.dropLastWhile { it.isBlank() }.takeLast(LINES).joinToString("\n"),
            style = OpenCodeTextStyles.caption2.copy(fontFamily = OpenCodeFonts.monospace, fontSize = 10.sp, lineHeight = 14.sp),
            color = Color(0xFFD6D6DA),
            minLines = LINES,
            maxLines = LINES,
            softWrap = false,
            modifier = Modifier.fillMaxWidth().background(Color.Black).padding(horizontal = 16.dp, vertical = 10.dp).clearAndSetSemantics {},
        )
        DropdownMenu(expanded = isHeld, onDismissRequest = { isHeld = false }) {
            DropdownMenuItem(text = { Text(pin) }, onClick = {
                isHeld = false
                onPin(name)
            })
        }
    }
}

private const val LINES = 5

private val Terminal.State.words: Int
    get() = when (this) {
        Terminal.State.NeedsYou -> R.string.terminals_state_needs_you
        Terminal.State.Working -> R.string.terminals_state_working
        Terminal.State.Quiet -> R.string.terminals_state_quiet
        Terminal.State.Done -> R.string.terminals_state_done
        Terminal.State.Stopped -> R.string.terminals_state_stopped
    }

@Composable
private fun Locked(lock: TerminalsFeature.Lock, modifier: Modifier, onUnlock: () -> Unit) {
    if (lock == TerminalsFeature.Lock.Asking) return
    Column(modifier.fillMaxSize().padding(32.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        val words = if (lock == TerminalsFeature.Lock.NoLock) R.string.terminals_no_lock else R.string.terminals_locked
        Text(stringResource(words), style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.secondaryText, textAlign = TextAlign.Center)
        TextButton(onClick = onUnlock) { Text(stringResource(R.string.terminals_unlock)) }
    }
}
