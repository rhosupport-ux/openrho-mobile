package ai.opencode.feature.settings.serverdetails

import ai.opencode.core.R as CoreR
import ai.opencode.core.store.collectState
import ai.opencode.core.ui.OpenCodeContentUnavailable
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.SettingsButtonRow
import ai.opencode.feature.settings.SettingsDivider
import ai.opencode.feature.settings.SettingsPageScaffold
import ai.opencode.feature.settings.SettingsRowFrame
import ai.opencode.feature.settings.SettingsStore
import ai.opencode.feature.settings.SettingsText
import ai.opencode.feature.settings.settingsSection
import ai.opencode.server.friendlyName
import ai.opencode.server.model.OpenCodeAutocompleteSkill
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.windowInsetsPadding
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * Settings › Skills: what this computer offers, each with a switch. Nothing is added or removed
 * here (iOS `SkillsView`).
 */
@Composable
fun SkillsSettingsView(store: SettingsStore) {
    val capabilities = rememberCapabilitiesStore(store, ServerCapabilitiesFeature.Page.Skills)
    val stateOrNull by capabilities.collectState()
    val serverID = stateOrNull?.server?.persistenceID
    LaunchedEffect(capabilities, serverID) { if (serverID != null) capabilities.send(ServerCapabilitiesFeature.Action.Task) }
    DisposableEffect(capabilities) { onDispose { capabilities.send(ServerCapabilitiesFeature.Action.Disappeared) } }
    CapabilitiesReturnRefresh(capabilities)
    val send = capabilities::send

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
        SettingsPageScaffold(title = stringResource(R.string.settings_skills_title), store = store) {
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
                if (state.skills.isEmpty()) {
                    item(key = "empty") {
                        SettingsRowFrame {
                            Text(
                                stringResource(R.string.settings_skills_empty, state.server.friendlyName),
                                style = SettingsText.summary,
                                color = OpenCodeTheme.colors.secondaryText,
                            )
                        }
                    }
                    val error = state.skillError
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
                        key = "skills",
                        footer = {
                            val error = state.skillError
                            val problem = state.loadProblem
                            when {
                                error != null -> Text(error, style = SettingsText.summary, color = OpenCodeTheme.colors.danger)
                                problem != null -> {
                                    Text(problem.sentence(), style = SettingsText.summary, color = OpenCodeTheme.colors.danger)
                                    TextButton(onClick = { send(ServerCapabilitiesFeature.Action.RefreshPulled) }) {
                                        Text(stringResource(CoreR.string.common_try_again))
                                    }
                                }
                                else -> Unit
                            }
                        },
                    ) {
                        state.skills.forEachIndexed { index, skill ->
                            if (index > 0) SettingsDivider(inset = true)
                            SkillRow(skill, state, send)
                        }
                    }
                }
            }
            state.loadProblem != null -> item(key = "problem") {
                CapabilitiesProblem(state.loadProblem!!, state.server.friendlyName, R.string.settings_skills_load_failed_title) {
                    send(ServerCapabilitiesFeature.Action.RefreshPulled)
                }
            }
            state.error != null -> item(key = "error") {
                OpenCodeContentUnavailable(
                    symbol = SFSymbol.ExclamationmarkTriangle,
                    title = stringResource(R.string.settings_skills_load_failed_title),
                    modifier = Modifier.fillMaxWidth().padding(top = 48.dp),
                    description = state.error,
                    action = stringResource(CoreR.string.common_try_again),
                    onAction = { send(ServerCapabilitiesFeature.Action.RefreshPulled) },
                )
            }
            else -> item(key = "loading") { CapabilitiesLoading(R.string.settings_skills_loading) }
        }
        }
        PullToRefreshDefaults.Indicator(
            state = refresh,
            isRefreshing = isRefreshing,
            modifier = Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.statusBars).padding(top = 64.dp),
        )
    }
}

@Composable
private fun SkillRow(
    skill: OpenCodeAutocompleteSkill,
    state: ServerCapabilitiesFeature.State,
    send: (ServerCapabilitiesFeature.Action) -> Unit,
) {
    SettingsRowFrame {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(skill.name, style = SettingsText.title, color = OpenCodeTheme.colors.text)
            val description = skill.description
            if (!description.isNullOrEmpty()) {
                Text(
                    description,
                    style = SettingsText.summary,
                    color = OpenCodeTheme.colors.secondaryText,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (skill.on == null) {
            Text(
                stringResource(R.string.settings_skills_on),
                style = SettingsText.summary,
                color = OpenCodeTheme.colors.secondaryText,
            )
        } else {
            Switch(
                checked = state.skillIsOn(skill),
                onCheckedChange = { send(ServerCapabilitiesFeature.Action.SkillToggled(skill.id, it)) },
                enabled = skill.id !in state.changingSkills,
                modifier = Modifier.semantics { contentDescription = skill.name },
            )
        }
    }
}
