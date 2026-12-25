package ai.opencode.feature.settings.atworknow

import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.core.store.rememberScope
import ai.opencode.core.ui.DialogSystemBars
import ai.opencode.core.ui.OpenCodeLargeTopBar
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.OpenCodeTopBarBackButton
import ai.opencode.core.ui.rememberOpenCodeLargeTopBarScrollBehavior
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.SettingsFeature
import ai.opencode.feature.settings.SettingsRowMinHeight
import ai.opencode.feature.settings.SettingsStore
import ai.opencode.feature.settings.SettingsText
import ai.opencode.feature.settings.settingsSection
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.OpenCodeServerHealth
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import java.time.Instant

/** The At Work Now page over the server page, in a full-screen dialog with its own Back. */
@Composable
fun AtWorkNowPresenter(parent: SettingsStore, onOpenSession: (OpenCodeServer, String) -> Unit) {
    val page by parent.observe { it.atWorkNow }
    val shown = page ?: return
    val store = parent.rememberScope(
        state = { it.atWorkNow ?: shown },
        action = { it: AtWorkNowFeature.Action -> SettingsFeature.Action.AtWorkNow(it) },
    )
    Dialog(
        onDismissRequest = { parent.send(SettingsFeature.Action.AtWorkNow(AtWorkNowFeature.Action.Closed)) },
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        DialogSystemBars()
        AtWorkNowPage(
            store = store,
            onOpenSession = onOpenSession,
            onClose = { parent.send(SettingsFeature.Action.AtWorkNow(AtWorkNowFeature.Action.Closed)) },
        )
    }
}

/** Settings › At Work Now: every saved computer, how it is doing, and the sessions at work now. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AtWorkNowPage(
    store: StoreOf<AtWorkNowFeature.State, AtWorkNowFeature.Action>,
    onOpenSession: (OpenCodeServer, String) -> Unit,
    onClose: () -> Unit,
) {
    val state by store.observe { it }
    val listState = rememberLazyListState()
    val scrollBehavior = rememberOpenCodeLargeTopBarScrollBehavior(listState)
    val lifecycleState by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val date = remember { dependency(DateClient) }

    LaunchedEffect(store) { store.send(AtWorkNowFeature.Action.Task) }
    LaunchedEffect(lifecycleState) {
        store.send(AtWorkNowFeature.Action.SceneChanged(lifecycleState.isAtLeast(Lifecycle.State.STARTED)))
    }
    DisposableEffect(store) {
        onDispose { store.send(AtWorkNowFeature.Action.Disappeared) }
    }
    LaunchedEffect(state.openRequest) {
        val request = state.openRequest ?: return@LaunchedEffect
        store.send(AtWorkNowFeature.Action.OpenHandled)
        onOpenSession(request.server, request.sessionID)
    }

    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = OpenCodeTheme.colors.groupedCanvas,
        topBar = {
            OpenCodeLargeTopBar(
                title = stringResource(R.string.settings_at_work_now_title),
                scrollBehavior = scrollBehavior,
                navigation = { OpenCodeTopBarBackButton(onClick = onClose) },
                containerColor = OpenCodeTheme.colors.groupedCanvas,
            )
        },
    ) { padding ->
        LazyColumn(
            state = listState,
            contentPadding = PaddingValues(
                top = padding.calculateTopPadding(),
                bottom = padding.calculateBottomPadding() + 24.dp,
            ),
            modifier = Modifier.fillMaxSize(),
        ) {
            when {
                state.isLoading -> item(key = "loading") {
                    Box(Modifier.fillMaxWidth().heightIn(min = 240.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                }
                state.computers.isEmpty() -> item(key = "empty") {
                    Text(
                        stringResource(R.string.settings_at_work_now_add_computer),
                        style = SettingsText.title,
                        color = OpenCodeTheme.colors.secondaryText,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 24.dp),
                    )
                }
                else -> state.computers.forEach { computer ->
                    settingsSection(key = "at-work-now-${computer.id}") {
                        ComputerBlock(computer, date.now()) { session -> onOpenSession(computer.server, session.id) }
                    }
                }
            }
        }
    }
}

@Composable
private fun ComputerBlock(
    computer: AtWorkNowFeature.Computer,
    now: Instant,
    onSession: (AtWorkNowFeature.Session) -> Unit,
) {
    val stateWords = reachWords(computer.reach)
    val hasMore = computer.health != null || AtWorkNowFeature.showsUpdateLine(computer) ||
        (computer.lastSeen != null && computer.lastAskFailed)
    val header = stringResource(R.string.settings_at_work_now_header, computer.name, stateWords)
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = SettingsRowMinHeight)
            .padding(horizontal = 16.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) { contentDescription = header },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            computer.name,
            style = SettingsText.title,
            color = OpenCodeTheme.colors.text,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            stateWords,
            style = SettingsText.title,
            color = reachColor(computer.reach),
            maxLines = 2,
            textAlign = TextAlign.End,
            modifier = Modifier.padding(start = 12.dp),
        )
    }

    Column(Modifier.fillMaxWidth().alpha(if (computer.lastAskFailed) 0.55f else 1f)) {
        val health = computer.health
        if (health != null) {
            HealthLine(
                label = stringResource(R.string.settings_at_work_now_processor),
                fraction = health.cpu?.busy?.coerceIn(0.0, 1.0),
                words = health.cpu?.busy?.let { AtWorkNowFeature.percentWords(it) }
                    ?: stringResource(R.string.settings_at_work_now_checking),
                low = false,
            )
            SpaceLine(stringResource(R.string.settings_at_work_now_memory), health.memory, memory = true)
            SpaceLine(stringResource(R.string.settings_at_work_now_disk), health.disk)
        } else if (AtWorkNowFeature.showsUpdateLine(computer)) {
            Text(
                stringResource(R.string.settings_at_work_now_update),
                style = SettingsText.summary,
                color = OpenCodeTheme.colors.secondaryText,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
            )
        }

        computer.sessionsAtWork.forEach { session -> SessionRow(session, onSession) }
    }

    // A session row brings its own room; a line of words or a bar at the end needs some below it.
    val lastSeen = computer.lastSeen
    if (lastSeen != null && computer.lastAskFailed) {
        Text(
            stringResource(
                R.string.settings_at_work_now_last_seen,
                AtWorkNowFeature.relativeWords(lastSeen, now),
            ),
            style = SettingsText.summary,
            color = OpenCodeTheme.colors.secondaryText,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
        )
    }
    if (hasMore && (computer.sessionsAtWork.isEmpty() || (lastSeen != null && computer.lastAskFailed))) {
        Spacer(Modifier.height(8.dp))
    }
}

@Composable
private fun SpaceLine(label: String, space: OpenCodeServerHealth.Space?, memory: Boolean = false) {
    val (words, low) = AtWorkNowFeature.spaceWords(space, memory)
    HealthLine(label, AtWorkNowFeature.freeFraction(space), words, low)
}

@Composable
private fun HealthLine(label: String, fraction: Double?, words: String, low: Boolean) {
    val value = if (low) {
        stringResource(R.string.settings_at_work_now_health_line_low, label, words)
    } else {
        stringResource(R.string.settings_at_work_now_health_line, label, words)
    }
    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics(mergeDescendants = true) { contentDescription = value },
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(label, style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
            Spacer(Modifier.width(8.dp))
            Text(words, style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText, modifier = Modifier.weight(1f))
            if (low) {
                Text(
                    stringResource(R.string.settings_at_work_now_low),
                    style = SettingsText.summary,
                    color = OpenCodeTheme.colors.warning,
                    modifier = Modifier.padding(start = 6.dp),
                )
            }
        }
        HealthBar(fraction, low)
    }
}

@Composable
private fun HealthBar(fraction: Double?, low: Boolean) {
    Box(
        Modifier
            .fillMaxWidth()
            .height(3.dp)
            .clip(RoundedCornerShape(1.5.dp))
            .background(OpenCodeTheme.colors.border),
    ) {
        if (fraction != null) {
            Box(
                Modifier
                    .fillMaxWidth(fraction.toFloat())
                    .fillMaxHeight()
                    .background(if (low) OpenCodeTheme.colors.warning else OpenCodeTheme.colors.selection),
            )
        }
    }
}

@Composable
private fun SessionRow(session: AtWorkNowFeature.Session, onSession: (AtWorkNowFeature.Session) -> Unit) {
    val title = session.title ?: stringResource(R.string.settings_at_work_now_untitled)
    val helpers = session.helpers
    val description = when {
        session.folder != null && helpers == 1 ->
            stringResource(R.string.settings_at_work_now_session_row_helpers_one, title, session.folder)
        session.folder != null && helpers > 1 ->
            stringResource(R.string.settings_at_work_now_session_row_helpers_many, title, session.folder, helpers)
        session.folder != null -> stringResource(R.string.settings_at_work_now_session_row, title, session.folder)
        helpers == 1 -> stringResource(R.string.settings_at_work_now_session_row_no_folder_one, title)
        helpers > 1 -> stringResource(R.string.settings_at_work_now_session_row_no_folder_many, title, helpers)
        else -> title
    }
    val opens = stringResource(R.string.settings_at_work_now_opens)
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(role = Role.Button) { onSession(session) }
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) {
                contentDescription = description
                onClick(label = opens) {
                    onSession(session)
                    true
                }
            },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                style = SettingsText.title,
                color = OpenCodeTheme.colors.text,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            session.folder?.let { folder ->
                Text(
                    folder,
                    style = SettingsText.summary,
                    color = OpenCodeTheme.colors.secondaryText,
                    maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis,
                )
            }
        }
        if (helpers > 0) {
            Text(
                if (helpers == 1) {
                    stringResource(R.string.settings_at_work_now_helper_one)
                } else {
                    stringResource(R.string.settings_at_work_now_helpers_many, helpers)
                },
                style = SettingsText.summary,
                color = OpenCodeTheme.colors.secondaryText,
                maxLines = 2,
                textAlign = TextAlign.End,
            )
        }
    }
}

@Composable
private fun reachWords(reach: AtWorkNowFeature.Reach): String = stringResource(
    when (reach) {
        AtWorkNowFeature.Reach.Waiting -> R.string.settings_at_work_now_checking
        AtWorkNowFeature.Reach.AtWork -> R.string.settings_at_work_now_at_work
        AtWorkNowFeature.Reach.Quiet -> R.string.settings_at_work_now_quiet
        AtWorkNowFeature.Reach.Off -> R.string.settings_at_work_now_off
        AtWorkNowFeature.Reach.SignInFailed -> R.string.settings_at_work_now_sign_in_failed
    },
)

@Composable
private fun reachColor(reach: AtWorkNowFeature.Reach): Color = when (reach) {
    AtWorkNowFeature.Reach.AtWork -> OpenCodeTheme.colors.done
    AtWorkNowFeature.Reach.Quiet -> OpenCodeTheme.colors.secondaryText
    AtWorkNowFeature.Reach.Off -> OpenCodeTheme.colors.danger
    AtWorkNowFeature.Reach.SignInFailed -> OpenCodeTheme.colors.warning
    AtWorkNowFeature.Reach.Waiting -> OpenCodeTheme.colors.secondaryText
}
