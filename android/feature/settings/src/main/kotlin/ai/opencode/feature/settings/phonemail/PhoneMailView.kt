package ai.opencode.feature.settings.phonemail

import ai.opencode.core.R as CoreR
import ai.opencode.core.store.Store
import ai.opencode.core.store.observe
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.ThisDevice
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.SettingsDivider
import ai.opencode.feature.settings.SettingsFeature
import ai.opencode.feature.settings.SettingsFooterText
import ai.opencode.feature.settings.SettingsPage
import ai.opencode.feature.settings.SettingsPageScaffold
import ai.opencode.feature.settings.SettingsRowFrame
import ai.opencode.feature.settings.SettingsSection
import ai.opencode.feature.settings.SettingsStore
import ai.opencode.feature.settings.SettingsText
import ai.opencode.feature.settings.SettingsToggleRow
import ai.opencode.feature.settings.atworknow.AtWorkNowFeature
import ai.opencode.feature.settings.footerText
import ai.opencode.feature.settings.phonemail.PhoneMailFeature.Action
import ai.opencode.feature.settings.phonemail.PhoneMailFeature.State
import ai.opencode.feature.settings.phonemail.PhoneMailFeature.Work
import ai.opencode.local.mail.PhoneMailItem
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.time.Instant

/** Settings › Mail on this phone: what came in, what the model says of it, and the mailboxes. */
@Composable
fun PhoneMailView(settings: SettingsStore) {
    val store = remember { Store(State(), PhoneMailFeature()) }
    val state by store.observe { it }
    LaunchedEffect(store) { store.send(Action.Task) }
    DisposableEffect(store) {
        onDispose {
            store.send(Action.Disappeared)
            store.close()
        }
    }

    SettingsPageScaffold(
        title = stringResource(R.string.settings_phone_mail_title, ThisDevice.name),
        onBack = { settings.send(SettingsFeature.Action.BackTapped) },
    ) {
        item(key = "intro") {
            SettingsFooterText(
                stringResource(R.string.settings_phone_mail_intro, ThisDevice.name),
                Modifier.padding(horizontal = 32.dp, vertical = 8.dp),
            )
        }
        if (!state.hasModel) {
            item(key = "no-model") {
                SettingsSection {
                    SettingsRowFrame(onClick = { settings.send(SettingsFeature.Action.PagePushed(SettingsPage.PhoneModels)) }) {
                        Text(stringResource(R.string.settings_phone_mail_no_model), style = SettingsText.title, color = OpenCodeTheme.colors.text)
                    }
                }
            }
        }
        if (state.mail.boxes.isNotEmpty()) {
            item(key = "check") { Check(state, store::send) }
            if (state.matter.isNotEmpty()) {
                item(key = "matter") { Mails(stringResource(R.string.settings_phone_mail_matters), state.matter) }
            }
            if (state.unsorted.isNotEmpty()) {
                item(key = "unsorted") { Mails(stringResource(R.string.settings_phone_mail_unsorted), state.unsorted) }
            }
            if (state.rest.isNotEmpty()) {
                item(key = "rest") {
                    SettingsSection {
                        SettingsRowFrame(onClick = { store.send(Action.RestTapped) }) {
                            Text(
                                stringResource(R.string.settings_phone_mail_rest, state.rest.size),
                                style = SettingsText.title,
                                color = OpenCodeTheme.colors.secondaryText,
                                modifier = Modifier.weight(1f),
                            )
                        }
                        if (state.showsRest) state.rest.forEach { Mail(it, divided = true) }
                    }
                }
            }
            item(key = "boxes") { Boxes(state, store::send) }
        }
        item(key = "add") { Add(state, store::send) }
    }

    state.confirmingRemove?.let { box ->
        OpenCodeAlertDialog(
            onDismissRequest = { store.send(Action.RemoveCancelled) },
            title = { Text(stringResource(R.string.settings_phone_mail_remove_title)) },
            text = { Text(stringResource(R.string.settings_phone_mail_remove_more, box.address, ThisDevice.name)) },
            confirmButton = {
                TextButton(onClick = { store.send(Action.RemoveConfirmed) }) { Text(stringResource(R.string.settings_phone_mail_remove)) }
            },
            dismissButton = {
                TextButton(onClick = { store.send(Action.RemoveCancelled) }) { Text(stringResource(R.string.settings_phone_mail_keep)) }
            },
        )
    }
}

@Composable
private fun Check(state: State, send: (Action) -> Unit) {
    SettingsSection(
        footer = {
            SettingsFooterText(stringResource(R.string.settings_phone_mail_by_itself_footer))
            if (state.mail.byItself && !state.mayNotify) SettingsFooterText(stringResource(R.string.settings_phone_mail_no_notices))
        },
    ) {
        SettingsRowFrame(onClick = { send(Action.CheckTapped) }, enabled = state.working == null) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    stringResource(if (state.working == Work.Checking) R.string.settings_phone_mail_checking else R.string.settings_phone_mail_check),
                    style = SettingsText.title.copy(fontWeight = FontWeight.SemiBold),
                    color = OpenCodeTheme.colors.text,
                )
                state.mail.checkedAt?.let {
                    Text(
                        stringResource(R.string.settings_phone_mail_checked, AtWorkNowFeature.relativeWords(Instant.ofEpochSecond(it), Instant.now())),
                        style = SettingsText.summary,
                        color = OpenCodeTheme.colors.secondaryText,
                    )
                }
            }
            if (state.working == Work.Checking) {
                CircularProgressIndicator()
                TextButton(onClick = { send(Action.CancelTapped) }) { Text(stringResource(CoreR.string.common_cancel)) }
            }
        }
        SettingsDivider()
        SettingsToggleRow(
            title = stringResource(R.string.settings_phone_mail_by_itself),
            checked = state.mail.byItself,
            onCheckedChange = { send(Action.ByItselfChanged(it)) },
        )
    }
}

@Composable
private fun Mails(header: String, items: List<PhoneMailItem>) {
    SettingsSection(header = header) {
        items.forEachIndexed { index, item -> Mail(item, divided = index > 0) }
    }
}

/** The sender and subject as they stand in the mail, and under them, marked as such, what the model says. Nothing here is a link. */
@Composable
private fun Mail(item: PhoneMailItem, divided: Boolean) {
    if (divided) SettingsDivider()
    SettingsRowFrame {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    item.sender.ifEmpty { stringResource(R.string.settings_phone_mail_no_sender) },
                    style = SettingsText.title.copy(fontWeight = FontWeight.SemiBold), color = OpenCodeTheme.colors.text,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
                )
                Text(
                    AtWorkNowFeature.relativeWords(Instant.ofEpochSecond(item.at), Instant.now()),
                    style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText,
                )
            }
            Text(
                item.subject.ifEmpty { stringResource(R.string.settings_phone_mail_no_subject) },
                style = SettingsText.title, color = OpenCodeTheme.colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            item.line?.let {
                Text(stringResource(R.string.settings_phone_mail_line, it), style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
            }
        }
    }
}

@Composable
private fun Boxes(state: State, send: (Action) -> Unit) {
    SettingsSection(header = stringResource(R.string.settings_phone_mail_boxes)) {
        state.mail.boxes.forEachIndexed { index, box ->
            if (index > 0) SettingsDivider()
            SettingsRowFrame {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(box.address, style = SettingsText.title, color = OpenCodeTheme.colors.text)
                    box.problem?.let { Text(it, style = SettingsText.summary, color = OpenCodeTheme.colors.destructive) }
                }
                TextButton(onClick = { send(Action.RemoveTapped(box.id)) }) {
                    Text(stringResource(R.string.settings_phone_mail_remove), color = OpenCodeTheme.colors.destructive)
                }
            }
        }
    }
}

@Composable
private fun Add(state: State, send: (Action) -> Unit) {
    val links = LocalUriHandler.current
    val maker = state.maker
    SettingsSection(
        header = stringResource(R.string.settings_phone_mail_add),
        footer = when {
            maker?.takesPassword == false -> footerText(stringResource(R.string.settings_phone_mail_no_password_here, maker.name))
            maker != null && !maker.appPassword -> footerText(stringResource(R.string.settings_phone_mail_usual_password_more, maker.name, ThisDevice.name))
            maker != null -> footerText(stringResource(R.string.settings_phone_mail_app_password_more, maker.name, ThisDevice.name))
            state.asksServer -> footerText(stringResource(R.string.settings_phone_mail_server_more))
            else -> footerText(stringResource(R.string.settings_phone_mail_reads_only, ThisDevice.name))
        },
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Field(state.address, R.string.settings_phone_mail_address, KeyboardType.Email) { send(Action.AddressChanged(it)) }
            if (state.asksServer) {
                Field(state.host, R.string.settings_phone_mail_server, KeyboardType.Uri) { send(Action.HostChanged(it)) }
                Field(state.port, R.string.settings_phone_mail_port, KeyboardType.Number) { send(Action.PortChanged(it)) }
            }
            if (state.takesPassword) {
                Field(state.password, if (maker?.appPassword == false) R.string.settings_resonance_password_header else R.string.settings_phone_mail_app_password, KeyboardType.Password, go = { send(Action.AddTapped) }) { send(Action.PasswordChanged(it)) }
            }
            state.problem?.let { Text(it, style = SettingsText.summary, color = OpenCodeTheme.colors.destructive) }
            maker?.let {
                TextButton(onClick = { runCatching { links.openUri(it.help) } }) {
                    Text(
                        stringResource(
                            when {
                                !it.takesPassword -> R.string.settings_phone_mail_read_why
                                !it.appPassword -> R.string.settings_phone_mail_allow_how
                                else -> R.string.settings_phone_mail_make_password
                            },
                            it.name,
                        ),
                        style = SettingsText.summary,
                    )
                }
                Text(stringResource(R.string.settings_phone_mail_opens, it.helpHost), style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = { send(Action.AddTapped) }, enabled = state.canAdd) {
                    Text(stringResource(R.string.settings_phone_mail_add), style = SettingsText.title.copy(fontWeight = FontWeight.SemiBold))
                }
                if (state.working == Work.Adding) {
                    CircularProgressIndicator()
                    TextButton(onClick = { send(Action.CancelTapped) }) { Text(stringResource(CoreR.string.common_cancel)) }
                }
            }
        }
    }
}

@Composable
private fun Field(value: String, hint: Int, keyboard: KeyboardType, go: (() -> Unit)? = null, change: (String) -> Unit) {
    OpenCodeTextField(
        value = value,
        onValueChange = change,
        modifier = Modifier.fillMaxWidth(),
        placeholder = stringResource(hint),
        singleLine = true,
        visualTransformation = if (keyboard == KeyboardType.Password) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = keyboard, imeAction = if (go == null) ImeAction.Next else ImeAction.Go),
        keyboardActions = KeyboardActions(onGo = { go?.invoke() }),
    )
}
