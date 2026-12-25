package ai.opencode.feature.settings.phoneconnectors

import ai.opencode.core.R as CoreR
import ai.opencode.core.store.Store
import ai.opencode.core.store.observe
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeSwitchDefaults
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.ThisDevice
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.SettingsDivider
import ai.opencode.feature.settings.SettingsFeature
import ai.opencode.feature.settings.SettingsFooterText
import ai.opencode.feature.settings.SettingsPageScaffold
import ai.opencode.feature.settings.SettingsRowFrame
import ai.opencode.feature.settings.SettingsSection
import ai.opencode.feature.settings.SettingsStore
import ai.opencode.feature.settings.SettingsText
import ai.opencode.feature.settings.footerText
import ai.opencode.feature.settings.phoneconnectors.PhoneConnectorsFeature.Action
import ai.opencode.feature.settings.phoneconnectors.PhoneConnectorsFeature.State
import ai.opencode.local.PhoneConnectorBook
import ai.opencode.local.PhoneConnectorCard
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp

/** Settings › Connectors on this phone: what the phone's own models may use, and which tools are on. */
@Composable
fun PhoneConnectorsView(settings: SettingsStore) {
    val store = remember { Store(State(), PhoneConnectorsFeature()) }
    val state by store.observe { it }
    LaunchedEffect(store) { store.send(Action.Task) }
    DisposableEffect(store) {
        onDispose {
            store.send(Action.Disappeared)
            store.close()
        }
    }

    SettingsPageScaffold(
        title = stringResource(R.string.settings_phone_connectors_title, ThisDevice.name),
        onBack = { settings.send(SettingsFeature.Action.BackTapped) },
    ) {
        item(key = "intro") {
            SettingsFooterText(
                stringResource(R.string.settings_phone_connectors_intro, ThisDevice.name),
                Modifier.padding(horizontal = 32.dp, vertical = 8.dp),
            )
        }
        if (!state.hasModel) {
            item(key = "no-model") {
                SettingsFooterText(
                    stringResource(R.string.settings_phone_connectors_no_model),
                    Modifier.padding(horizontal = 32.dp, vertical = 8.dp),
                )
            }
        }
        state.problem?.let { problem ->
            item(key = "problem") {
                SettingsSection {
                    SettingsRowFrame {
                        Text(problem, style = SettingsText.title, color = OpenCodeTheme.colors.text)
                    }
                }
            }
        }
        if (!state.hasOurs) {
            item(key = "ours") {
                SettingsSection(
                    footer = footerText(stringResource(R.string.settings_phone_connectors_ours_footer)),
                ) {
                    SettingsRowFrame(onClick = { store.send(Action.OursTapped) }, enabled = state.working == null) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                stringResource(R.string.settings_phone_connectors_ours),
                                style = SettingsText.title.copy(fontWeight = FontWeight.SemiBold),
                                color = OpenCodeTheme.colors.text,
                            )
                            Text(
                                stringResource(R.string.settings_phone_connectors_ours_more),
                                style = SettingsText.summary,
                                color = OpenCodeTheme.colors.secondaryText,
                            )
                        }
                    }
                }
            }
        }
        items(state.cards, key = { it.id }) { card ->
            ConnectorSection(card, working = state.working, send = store::send)
        }
        item(key = "another") {
            Another(state, store::send)
        }
    }

    state.confirmingRemove?.let { card ->
        OpenCodeAlertDialog(
            onDismissRequest = { store.send(Action.RemoveCancelled) },
            title = { Text(stringResource(R.string.settings_phone_connectors_remove_title)) },
            text = { Text(stringResource(R.string.settings_phone_connectors_remove_more, ThisDevice.name, card.name)) },
            confirmButton = {
                TextButton(onClick = { store.send(Action.RemoveConfirmed) }) {
                    Text(stringResource(R.string.settings_phone_connectors_remove))
                }
            },
            dismissButton = {
                TextButton(onClick = { store.send(Action.RemoveCancelled) }) {
                    Text(stringResource(R.string.settings_phone_connectors_keep))
                }
            },
        )
    }
}

/** One connector: its address, its tools with a switch each, and the two things to do with it. */
@Composable
private fun ConnectorSection(card: PhoneConnectorCard, working: String?, send: (Action) -> Unit) {
    var expanded by rememberSaveable(card.id) { mutableStateOf(false) }
    val locked = working != null
    SettingsSection(
        header = card.name,
        footer = if (card.on.isEmpty()) footerText(stringResource(R.string.settings_phone_connectors_footer, PhoneConnectorBook.MOST_TOOLS)) else null,
    ) {
        SettingsRowFrame(onClick = { expanded = !expanded }) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    if (card.on.isEmpty()) stringResource(R.string.settings_phone_connectors_pick)
                    else stringResource(R.string.settings_phone_connectors_on, card.on.size, card.tools.size),
                    style = SettingsText.title,
                    color = OpenCodeTheme.colors.text,
                )
                Text(card.address.substringAfter("://").substringBefore('/'), style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
            }
        }
        if (expanded) {
            card.tools.forEach { tool ->
                SettingsDivider()
                SettingsRowFrame {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(tool.name, style = SettingsText.title, color = OpenCodeTheme.colors.text)
                        Text(
                            tool.summary,
                            style = SettingsText.summary,
                            color = OpenCodeTheme.colors.secondaryText,
                            maxLines = 2,
                        )
                    }
                    Switch(
                        checked = card.on.contains(tool.name),
                        onCheckedChange = { send(Action.ToolTapped(card.id, tool.name, it)) },
                        enabled = !locked,
                        colors = OpenCodeSwitchDefaults.colors(),
                    )
                }
            }
        }
        SettingsDivider()
        SettingsRowFrame {
            TextButton(onClick = { send(Action.RenewTapped(card.id)) }, enabled = !locked) {
                Text(stringResource(R.string.settings_phone_connectors_check))
            }
            if (working == card.id) {
                CircularProgressIndicator(Modifier.padding(horizontal = 8.dp))
                TextButton(onClick = { send(Action.CancelTapped) }) { Text(stringResource(CoreR.string.common_cancel)) }
            }
            Row(Modifier.weight(1f), horizontalArrangement = Arrangement.End) {
                TextButton(onClick = { send(Action.RemoveTapped(card.id)) }, enabled = !locked) {
                    Text(stringResource(R.string.settings_phone_connectors_remove), color = OpenCodeTheme.colors.destructive)
                }
            }
        }
    }
}

/** Another One, by Its Address. */
@Composable
private fun Another(state: State, send: (Action) -> Unit) {
    SettingsSection(
        header = stringResource(R.string.settings_phone_connectors_another),
        footer = footerText(stringResource(R.string.settings_phone_connectors_another_footer, ThisDevice.name)),
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OpenCodeTextField(
                value = state.address,
                onValueChange = { send(Action.AddressChanged(it)) },
                modifier = Modifier.fillMaxWidth(),
                placeholder = stringResource(R.string.settings_phone_connectors_address_hint),
                singleLine = true,
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
                keyboardActions = KeyboardActions(onGo = { send(Action.AddTapped) }),
            )
            if (state.showsKey) {
                OpenCodeTextField(
                    value = state.key,
                    onValueChange = { send(Action.KeyChanged(it)) },
                    modifier = Modifier.fillMaxWidth(),
                    placeholder = stringResource(R.string.settings_phone_connectors_key),
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Password, imeAction = ImeAction.Go),
                    keyboardActions = KeyboardActions(onGo = { send(Action.AddTapped) }),
                )
            } else {
                TextButton(onClick = { send(Action.KeyShown) }) {
                    Text(stringResource(R.string.settings_phone_connectors_key_show), style = SettingsText.summary)
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = { send(Action.AddTapped) }, enabled = state.canAdd) {
                    Text(
                        stringResource(R.string.settings_phone_connectors_connect),
                        style = SettingsText.title.copy(fontWeight = FontWeight.SemiBold),
                    )
                }
                if (state.working == State.ADDING) {
                    CircularProgressIndicator()
                    TextButton(onClick = { send(Action.CancelTapped) }) { Text(stringResource(CoreR.string.common_cancel)) }
                }
            }
        }
    }
}