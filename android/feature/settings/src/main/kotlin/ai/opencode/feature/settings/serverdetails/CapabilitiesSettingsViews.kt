package ai.opencode.feature.settings.serverdetails

import ai.opencode.core.R as CoreR
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.scope
import ai.opencode.core.ui.AlertTextFields
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeContentUnavailable
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.SettingsFeature
import ai.opencode.feature.settings.SettingsStore
import ai.opencode.feature.settings.SettingsText
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner

internal typealias CapabilitiesStore = StoreOf<ServerCapabilitiesFeature.State?, ServerCapabilitiesFeature.Action>

/** Settings scoped to its Skills or Connectors child. */
@Composable
internal fun rememberCapabilitiesStore(store: SettingsStore, page: ServerCapabilitiesFeature.Page): CapabilitiesStore =
    remember(store, page) {
        store.scope(
            state = { if (page == ServerCapabilitiesFeature.Page.Skills) it.skills else it.connectors },
            action = { action ->
                if (page == ServerCapabilitiesFeature.Page.Skills) SettingsFeature.Action.Skills(action)
                else SettingsFeature.Action.Connectors(action)
            },
        )
    }

/** Reads the list again when the app comes back, not on the first resume (Task reads then). */
@Composable
internal fun CapabilitiesReturnRefresh(store: CapabilitiesStore) {
    val lifecycleOwner = LocalLifecycleOwner.current
    var first by remember { mutableStateOf(true) }
    LifecycleResumeEffect(lifecycleOwner) {
        if (first) first = false else store.send(ServerCapabilitiesFeature.Action.RefreshPulled)
        onPauseOrDispose { }
    }
}

/** One sentence under a list that is still showing. */
@Composable
internal fun ServerCapabilitiesFeature.PageProblem.sentence(): String = when (this) {
    is ServerCapabilitiesFeature.PageProblem.Unreachable -> stringResource(R.string.settings_capabilities_unreachable, name)
    ServerCapabilitiesFeature.PageProblem.TooOld -> stringResource(R.string.settings_capabilities_too_old)
    is ServerCapabilitiesFeature.PageProblem.Other -> message
}

@Composable
internal fun CapabilitiesProblem(
    problem: ServerCapabilitiesFeature.PageProblem,
    serverName: String,
    loadFailedTitle: Int,
    onRetry: () -> Unit,
) {
    when (problem) {
        is ServerCapabilitiesFeature.PageProblem.Unreachable -> OpenCodeContentUnavailable(
            symbol = SFSymbol.WifiExclamationmark,
            title = stringResource(R.string.settings_capabilities_unreachable_title, problem.name),
            modifier = Modifier.fillMaxWidth().padding(top = 48.dp),
            description = stringResource(R.string.settings_capabilities_unreachable_description),
            action = stringResource(CoreR.string.common_try_again),
            onAction = onRetry,
        )
        ServerCapabilitiesFeature.PageProblem.TooOld -> OpenCodeContentUnavailable(
            symbol = SFSymbol.Desktopcomputer,
            title = stringResource(R.string.settings_capabilities_update_title, serverName),
            modifier = Modifier.fillMaxWidth().padding(top = 48.dp),
            description = stringResource(R.string.settings_capabilities_update_description),
            action = stringResource(CoreR.string.common_try_again),
            onAction = onRetry,
        )
        is ServerCapabilitiesFeature.PageProblem.Other -> OpenCodeContentUnavailable(
            symbol = SFSymbol.ExclamationmarkTriangle,
            title = stringResource(loadFailedTitle),
            modifier = Modifier.fillMaxWidth().padding(top = 48.dp),
            description = problem.message,
            action = stringResource(CoreR.string.common_try_again),
            onAction = onRetry,
        )
    }
}

/** The “Paste the Code” alert for a `code` mode sign-in, for every page that can sign in. */
@Composable
internal fun CapabilitiesCodeAlert(state: ServerCapabilitiesFeature.State, send: (ServerCapabilitiesFeature.Action) -> Unit) {
    var code by rememberSaveable { mutableStateOf("") }
    OpenCodeAlertDialog(
        onDismissRequest = { send(ServerCapabilitiesFeature.Action.CodeCancelled) },
        title = { Text("Paste the Code") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                val instructions = state.signIn?.attempt?.instructions.orEmpty()
                if (instructions.isNotEmpty()) Text(instructions)
                OpenCodeTextField(
                    value = code,
                    onValueChange = { code = it },
                    label = "Code",
                    trailingIcon = AlertTextFields.clearButton(code) { code = "" },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false),
                )
            }
        },
        confirmButton = {
            TextButton(onClick = {
                send(ServerCapabilitiesFeature.Action.CodeSubmitted(code))
                code = ""
            }) { Text("Sign In") }
        },
        dismissButton = {
            TextButton(onClick = { send(ServerCapabilitiesFeature.Action.CodeCancelled) }) { Text("Cancel") }
        },
    )
}

@Composable
internal fun CapabilitiesLoading(text: Int) {
    Box(Modifier.fillMaxWidth().heightIn(min = 240.dp), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            CircularProgressIndicator()
            Text(stringResource(text), style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
        }
    }
}
