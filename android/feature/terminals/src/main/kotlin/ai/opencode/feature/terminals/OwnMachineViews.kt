// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.core.dependencies.PasteboardClient
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeFonts
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeRadius
import ai.opencode.core.ui.OpenCodeSecondaryButton
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.terminals.TerminalsFeature.Action
import ai.opencode.feature.terminals.TerminalsFeature.Reach
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

/** What stands between the person and a machine they reach by ssh, and the way on where there is one. */
@Composable
internal fun MachineAtTheDoor(computer: TerminalsFeature.Computer, send: (Action) -> Unit) {
    val detail = computer.detail.orEmpty()
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        val words = when (computer.reach) {
            Reach.NewServer -> R.string.terminals_machine_new
            Reach.ChangedServer -> R.string.terminals_machine_changed
            else -> R.string.terminals_machine_key
        }
        val color = if (computer.reach == Reach.ChangedServer) OpenCodeTheme.colors.destructive else OpenCodeTheme.colors.secondaryText
        Text(stringResource(words), style = OpenCodeTextStyles.body, color = color)
        val shown = if (computer.reach == Reach.KeyNotThere) lineToPaste(detail) else detail
        SelectionContainer {
            Text(
                shown,
                style = OpenCodeTextStyles.footnote.copy(fontFamily = OpenCodeFonts.monospace),
                color = OpenCodeTheme.colors.text,
                modifier = Modifier
                    .fillMaxWidth()
                    .background(OpenCodeTheme.colors.groupedCard, RoundedCornerShape(OpenCodeRadius.card))
                    .padding(16.dp)
                    .testTag("machine-detail"),
            )
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when (computer.reach) {
                Reach.NewServer -> OpenCodePrimaryButton(stringResource(R.string.terminals_machine_trust), onClick = { send(Action.MachineTrusted(computer.id, detail)) })
                Reach.KeyNotThere -> {
                    OpenCodePrimaryButton(stringResource(R.string.terminals_machine_copy), onClick = { scope.launch { dependency(PasteboardClient).setString(shown) } })
                    OpenCodeSecondaryButton(stringResource(R.string.terminals_machine_try), onClick = { send(Action.AskAgainTapped(computer.id)) })
                }
                else -> Unit
            }
        }
    }
}

/** A machine without OpenRho: what it's called, where it is and who signs in. No password anywhere. */
@Composable
internal fun AddMachine(onAdd: (OwnMachine) -> Unit, onClose: () -> Unit) {
    var name by rememberSaveable { mutableStateOf("") }
    var address by rememberSaveable { mutableStateOf("") }
    var user by rememberSaveable { mutableStateOf("") }
    val machine = OwnMachine.of(name, address, user)
    val plain = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false, keyboardType = KeyboardType.Uri)
    OpenCodeAlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.terminals_machine_add)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.terminals_machine_add_words))
                OpenCodeTextField(address, { address = it }, Modifier.fillMaxWidth().testTag("machine-address"), label = stringResource(R.string.terminals_machine_address), singleLine = true, keyboardOptions = plain)
                OpenCodeTextField(user, { user = it }, Modifier.fillMaxWidth().testTag("machine-user"), label = stringResource(R.string.terminals_machine_user), singleLine = true, keyboardOptions = plain)
                OpenCodeTextField(name, { name = it }, Modifier.fillMaxWidth().testTag("machine-name"), label = stringResource(R.string.terminals_machine_name), singleLine = true)
            }
        },
        confirmButton = {
            TextButton(enabled = machine != null, onClick = { machine?.let(onAdd) }) { Text(stringResource(ai.opencode.core.R.string.common_add)) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(ai.opencode.core.R.string.common_cancel)) } },
    )
}
