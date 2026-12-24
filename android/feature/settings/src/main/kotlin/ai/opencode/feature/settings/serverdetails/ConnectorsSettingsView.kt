package ai.opencode.feature.settings.serverdetails

import ai.opencode.core.R as CoreR
import ai.opencode.core.diagnostics.HidesFromScreenshots
import ai.opencode.core.store.collectState
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeContentUnavailable
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.openCodeTapTarget
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.SettingsButtonRow
import ai.opencode.feature.settings.SettingsDivider
import ai.opencode.feature.settings.SettingsPageScaffold
import ai.opencode.feature.settings.SettingsRowFrame
import ai.opencode.feature.settings.SettingsStore
import ai.opencode.feature.settings.SettingsText
import ai.opencode.feature.settings.settingsSection
import ai.opencode.server.friendlyName
import ai.opencode.server.model.OpenCodeMCPServer
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.pullToRefresh
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * Settings › Connectors: the computer's MCP servers, each with its state in words and a switch.
 * Nothing is added or removed here (iOS `ConnectorsView`).
 */
@Composable
fun ConnectorsSettingsView(store: SettingsStore) {
    val capabilities = rememberCapabilitiesStore(store, ServerCapabilitiesFeature.Page.Connectors)
    val stateOrNull by capabilities.collectState()
    val serverID = stateOrNull?.server?.persistenceID
    LaunchedEffect(capabilities, serverID) { if (serverID != null) capabilities.send(ServerCapabilitiesFeature.Action.Task) }
    DisposableEffect(capabilities) { onDispose { capabilities.send(ServerCapabilitiesFeature.Action.Disappeared) } }
    CapabilitiesReturnRefresh(capabilities)
    val send = capabilities::send
    var reasonFor by remember { mutableStateOf<OpenCodeMCPServer?>(null) }

    val refresh = rememberPullToRefreshState()
    var pulled by remember { mutableStateOf(false) }
    val isLoading = stateOrNull?.isLoading == true
    LaunchedEffect(isLoading) { if (!isLoading) pulled = false }
    val isRefreshing = pulled && isLoading

    Box(
        Modifier.pullToRefresh(
            isRefreshing = isRefreshing,
            state = refresh,
            enabled = stateOrNull != null,
            onRefresh = {
                pulled = true
                send(ServerCapabilitiesFeature.Action.RefreshPulled)
            },
        ),
    ) {
        SettingsPageScaffold(title = stringResource(R.string.settings_connectors_title), store = store) {
        val state = stateOrNull ?: return@SettingsPageScaffold
        when {
            state.needsDoor -> item(key = "door") {
                SettingsButtonRow(
                    title = stringResource(R.string.settings_keydoor_let_in),
                    onClick = { send(ServerCapabilitiesFeature.Action.DoorTapped) },
                    symbol = SFSymbol.KeyFill,
                )
            }
            state.capabilities != null -> {
                if (state.mcpServers.isEmpty()) {
                    item(key = "empty") {
                        SettingsRowFrame {
                            Text(
                                stringResource(R.string.settings_connectors_empty, state.server.friendlyName),
                                style = SettingsText.summary,
                                color = OpenCodeTheme.colors.secondaryText,
                            )
                        }
                    }
                    val error = state.mcpError
                    val problem = state.loadProblem
                    if (error != null || problem != null) {
                        item(key = "empty-problem") {
                            Column(
                                Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 8.dp),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    error ?: problem!!.sentence(),
                                    style = SettingsText.summary,
                                    color = OpenCodeTheme.colors.danger,
                                )
                                TextButton(onClick = { send(ServerCapabilitiesFeature.Action.RefreshPulled) }) {
                                    Text(stringResource(CoreR.string.common_try_again))
                                }
                            }
                        }
                    }
                } else {
                    settingsSection(
                        key = "connectors",
                        footer = {
                            val error = state.mcpError
                            val problem = state.loadProblem
                            when {
                                error != null -> Text(error, style = SettingsText.summary, color = OpenCodeTheme.colors.danger)
                                problem != null -> {
                                    Text(problem.sentence(), style = SettingsText.summary, color = OpenCodeTheme.colors.danger)
                                    TextButton(onClick = { send(ServerCapabilitiesFeature.Action.RefreshPulled) }) {
                                        Text(stringResource(CoreR.string.common_try_again))
                                    }
                                }
                                state.mcpServers.any { it.may != null && it.status != OpenCodeMCPServer.Status.Disabled } ->
                                    Text(stringResource(R.string.settings_connectors_may_note), style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
                                else -> Unit
                            }
                        },
                    ) {
                        state.mcpServers.forEachIndexed { index, mcp ->
                            if (index > 0) SettingsDivider(inset = true)
                            ConnectorRow(
                                mcp = mcp,
                                computer = state.server.friendlyName,
                                isChanging = mcp.name in state.changingMCP,
                                signInOption = state.signInOption(mcp),
                                onToggle = { send(ServerCapabilitiesFeature.Action.ConnectorToggled(mcp.name, it)) },
                                onChoose = { send(ServerCapabilitiesFeature.Action.ConnectorChosen(mcp.name, it)) },
                                onSignIn = { send(ServerCapabilitiesFeature.Action.SignInTapped(mcp.name)) },
                                onTryAgain = { send(ServerCapabilitiesFeature.Action.ConnectTapped(mcp.name)) },
                                onShowReason = { reasonFor = mcp },
                            )
                        }
                    }
                }
            }
            state.loadProblem != null -> item(key = "problem") {
                CapabilitiesProblem(state.loadProblem!!, state.server.friendlyName, R.string.settings_connectors_load_failed_title) {
                    send(ServerCapabilitiesFeature.Action.RefreshPulled)
                }
            }
            state.error != null -> item(key = "error") {
                OpenCodeContentUnavailable(
                    symbol = SFSymbol.ExclamationmarkTriangle,
                    title = stringResource(R.string.settings_connectors_load_failed_title),
                    modifier = Modifier.fillMaxWidth().padding(top = 48.dp),
                    description = state.error,
                    action = stringResource(CoreR.string.common_try_again),
                    onAction = { send(ServerCapabilitiesFeature.Action.RefreshPulled) },
                )
            }
            else -> item(key = "loading") { CapabilitiesLoading(R.string.settings_connectors_loading) }
        }
        }
        PullToRefreshDefaults.Indicator(
            state = refresh,
            isRefreshing = isRefreshing,
            modifier = Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.statusBars).padding(top = 64.dp),
        )
    }

    stateOrNull?.let { state -> if (state.awaitingCode) CapabilitiesCodeAlert(state, send) }
    HidesFromScreenshots(shown = stateOrNull?.awaitingCode == true)

    reasonFor?.let { mcp ->
        OpenCodeAlertDialog(
            onDismissRequest = { reasonFor = null },
            title = { Text(stringResource(R.string.settings_connectors_reason_title, ServerBrand.mcp(mcp.name).name)) },
            text = { Text(mcp.connectorReason ?: stringResource(R.string.settings_connectors_unknown_reason)) },
            confirmButton = {
                TextButton(onClick = {
                    send(ServerCapabilitiesFeature.Action.ConnectTapped(mcp.name))
                    reasonFor = null
                }) { Text(stringResource(R.string.settings_connectors_try_again)) }
            },
            dismissButton = {
                TextButton(onClick = { reasonFor = null }) { Text(stringResource(CoreR.string.common_ok)) }
            },
        )
    }
}

@Composable
private fun ConnectorRow(
    mcp: OpenCodeMCPServer,
    computer: String,
    isChanging: Boolean,
    signInOption: ServerCapabilitiesFeature.SignInOption?,
    onToggle: (Boolean) -> Unit,
    onChoose: (OpenCodeMCPServer.May) -> Unit,
    onSignIn: () -> Unit,
    onTryAgain: () -> Unit,
    onShowReason: () -> Unit,
) {
    val name = ServerBrand.mcp(mcp.name).name
    val words = mcp.status.connectorWords
    val canToggle = when (mcp.status) {
        OpenCodeMCPServer.Status.Connected, OpenCodeMCPServer.Status.Disabled, is OpenCodeMCPServer.Status.Unknown -> true
        else -> false
    }
    val showsReason = mcp.connectorReason != null &&
        (mcp.status is OpenCodeMCPServer.Status.Failed || mcp.status is OpenCodeMCPServer.Status.Unknown)

    SettingsRowFrame {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(name, style = SettingsText.title, color = OpenCodeTheme.colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (isChanging) CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 2.dp)
                if (showsReason) {
                    TextButton(
                        onClick = onShowReason,
                        modifier = Modifier.openCodeTapTarget(),
                    ) {
                        Text(words, style = SettingsText.summary, color = mcp.status.tintColor())
                    }
                } else {
                    Text(words, style = SettingsText.summary, color = mcp.status.tintColor())
                }
            }
            mcp.may?.takeIf { mcp.status != OpenCodeMCPServer.Status.Disabled }?.let { ConnectorChoice(name, it, enabled = !isChanging, onChoose) }
            when {
                mcp.status is OpenCodeMCPServer.Status.NeedsAuth -> when (signInOption) {
                    ServerCapabilitiesFeature.SignInOption.Button -> CapsuleAction(
                        title = stringResource(R.string.settings_connectors_sign_in),
                        kind = CapsuleKind.Prominent,
                        onClick = onSignIn,
                    )
                    ServerCapabilitiesFeature.SignInOption.SignInOnComputer -> Text(
                        stringResource(R.string.settings_connectors_sign_in_on_computer, computer),
                        style = SettingsText.summary,
                        color = OpenCodeTheme.colors.secondaryText,
                    )
                    ServerCapabilitiesFeature.SignInOption.ChangeAtComputer, null -> Text(
                        stringResource(R.string.settings_connectors_change_at_computer, computer),
                        style = SettingsText.summary,
                        color = OpenCodeTheme.colors.secondaryText,
                    )
                }
                mcp.status is OpenCodeMCPServer.Status.Failed || mcp.status is OpenCodeMCPServer.Status.Unknown -> CapsuleAction(
                    title = stringResource(R.string.settings_connectors_try_again),
                    kind = CapsuleKind.Inverse,
                    onClick = onTryAgain,
                )
                else -> Unit
            }
        }
        Switch(
            checked = mcp.status.connectorSwitchOn,
            onCheckedChange = onToggle,
            enabled = canToggle && !isChanging,
            modifier = Modifier.semantics {
                contentDescription = name
                stateDescription = words
            },
        )
    }
}

/** What agents may do with it: the computer's own words. */
@Composable
private fun ConnectorChoice(name: String, may: OpenCodeMCPServer.May, enabled: Boolean, onChoose: (OpenCodeMCPServer.May) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    val label = stringResource(R.string.settings_connectors_may, name)
    val words = stringResource(may.words)
    Box {
        TextButton(
            onClick = { isOpen = true },
            enabled = enabled,
            modifier = Modifier.openCodeTapTarget().testTag("connectors-may-$name").semantics {
                contentDescription = label
                stateDescription = words
            },
        ) {
            Text(words, style = SettingsText.summary)
            OpenCodeIcon(SFSymbol.ChevronUpChevronDown, contentDescription = null, size = 14.dp)
        }
        DropdownMenu(expanded = isOpen, onDismissRequest = { isOpen = false }) {
            for (choice in OpenCodeMCPServer.May.entries.filter { it != OpenCodeMCPServer.May.reads || may == it }) {
                DropdownMenuItem(
                    text = { Text(stringResource(choice.words)) },
                    onClick = { isOpen = false; onChoose(choice) },
                    trailingIcon = if (choice == may) ({ OpenCodeIcon(SFSymbol.Checkmark, contentDescription = null, size = 18.dp) }) else null,
                )
            }
        }
    }
}

private val OpenCodeMCPServer.May.words: Int
    get() = when (this) {
        OpenCodeMCPServer.May.allow -> R.string.settings_connectors_may_allow
        OpenCodeMCPServer.May.ask -> R.string.settings_connectors_may_ask
        OpenCodeMCPServer.May.never -> R.string.settings_connectors_may_never
        OpenCodeMCPServer.May.reads -> R.string.settings_connectors_may_reads
    }
