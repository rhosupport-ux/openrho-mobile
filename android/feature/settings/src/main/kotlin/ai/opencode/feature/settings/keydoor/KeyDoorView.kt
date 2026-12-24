package ai.opencode.feature.settings.keydoor

import ai.opencode.core.R as CoreR
import ai.opencode.core.diagnostics.HidesFromScreenshots
import ai.opencode.core.ui.DialogSystemBars
import ai.opencode.core.ui.OpenCodeButtonDefaults
import ai.opencode.core.ui.OpenCodeFonts
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeSecondaryButton
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.OpenCodeTopBar
import ai.opencode.core.ui.SuccessMoment
import ai.opencode.core.ui.SuccessState
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.keydoor.KeyDoorFeature.Action
import ai.opencode.feature.settings.keydoor.KeyDoorFeature.Problem
import ai.opencode.feature.settings.keydoor.KeyDoorFeature.Step
import ai.opencode.feature.settings.servers.CodeScannerView
import ai.opencode.feature.settings.servers.ScannerOtherWay
import ai.opencode.feature.settings.servers.ScannerWords
import ai.opencode.server.friendlyName
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

/** "Let This Phone Add Keys" over Settings, full screen. Back closes it like Cancel. */
@Composable
internal fun KeyDoorPresenter(state: KeyDoorFeature.State, send: (Action) -> Unit) {
    Dialog(
        onDismissRequest = { send(Action.Closed) },
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        HidesFromScreenshots()
        // The scanner stands on the camera picture, where white bar icons are right.
        if (state.step != Step.Scan) DialogSystemBars()
        KeyDoorView(state, send, Modifier.fillMaxSize())
    }
}

@Composable
internal fun KeyDoorView(state: KeyDoorFeature.State, send: (Action) -> Unit, modifier: Modifier = Modifier) {
    if (state.step == Step.Scan) {
        CodeScannerView(
            words = ScannerWords(
                title = stringResource(R.string.settings_keydoor_title),
                hint = stringResource(R.string.settings_keydoor_hint),
                noCamera = stringResource(R.string.settings_keydoor_without_camera),
                cameraOff = stringResource(R.string.settings_keydoor_camera_off),
            ),
            otherWay = ScannerOtherWay(
                label = stringResource(R.string.settings_keydoor_use_digits),
                hintLabel = stringResource(R.string.settings_keydoor_no_camera),
            ) { send(Action.NoCameraTapped) },
            onScanned = { send(Action.Scanned(it)) },
            onCancel = { send(Action.Closed) },
            modifier = modifier,
        )
        return
    }
    Page(modifier, onCancel = { send(Action.Closed) }) { padding ->
        when (val step = state.step) {
            Step.Scan -> Unit
            Step.Meeting -> Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            is Step.Digits -> DigitsStep(step, send, Modifier.padding(padding))
            is Step.Connecting, Step.Connected, is Step.Failed -> Box(Modifier.fillMaxSize().padding(padding)) {
                // A new try gets a new circle.
                key(state.attempt) {
                    SuccessMoment(moment(state), state.celebration) { send(Action.Finished) }
                }
                if (step is Step.Failed) {
                    OpenCodePrimaryButton(
                        stringResource(CoreR.string.common_try_again),
                        onClick = { send(Action.RetryTapped) },
                        modifier = Modifier.align(Alignment.BottomCenter).widthIn(max = 480.dp).fillMaxWidth().padding(24.dp),
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Page(modifier: Modifier, onCancel: () -> Unit, content: @Composable (PaddingValues) -> Unit) = Scaffold(
    modifier = modifier.imePadding(),
    containerColor = OpenCodeTheme.colors.canvas,
    topBar = {
        OpenCodeTopBar(
            centerTitle = true,
            hairline = false,
            containerColor = OpenCodeTheme.colors.canvas,
            contentColor = OpenCodeTheme.colors.text,
            title = {
                Text(stringResource(R.string.settings_keydoor_title), Modifier.semantics { heading() }, style = OpenCodeTextStyles.headline)
            },
            navigation = { TextButton(onClick = onCancel) { Text(stringResource(CoreR.string.common_cancel), color = OpenCodeTheme.colors.text) } },
        )
    },
    content = content,
)

@Composable
private fun moment(state: KeyDoorFeature.State): SuccessState {
    val name = state.server.friendlyName
    return when (val step = state.step) {
        is Step.Failed -> SuccessState.Failed(problem(step.problem, name))
        is Step.Connecting -> SuccessState.Connecting(stringResource(R.string.settings_keydoor_connecting, name), step.done, KeyDoorFeature.STEPS)
        else -> SuccessState.Connected(stringResource(R.string.settings_keydoor_connected, name))
    }
}

/** Why it stopped, and what to do now. */
@Composable
private fun problem(problem: Problem, name: String): String = when (problem) {
    Problem.OtherCode -> stringResource(R.string.settings_keydoor_other_code)
    Problem.Unsupported -> stringResource(R.string.settings_keydoor_unsupported, name)
    Problem.Closed -> stringResource(R.string.settings_keydoor_closed)
    Problem.NotThatComputer -> stringResource(R.string.settings_keydoor_not_that_computer, name)
    Problem.WrongDigits -> stringResource(R.string.settings_keydoor_wrong_digits)
    Problem.Unreachable -> stringResource(R.string.settings_keydoor_unreachable, name)
    Problem.Other -> stringResource(R.string.settings_keydoor_other)
}

@Composable
private fun DigitsStep(step: Step.Digits, send: (Action) -> Unit, modifier: Modifier) {
    // Emptied after a wrong try.
    var typed by remember(step.left) { mutableStateOf("") }
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Instruction(stringResource(R.string.settings_keydoor_digits))
            // Read one by one: a number of its own would be heard as thousands.
            val spoken = step.digits.toList().joinToString(" ")
            Text(
                "${step.digits.take(3)} ${step.digits.drop(3)}",
                Modifier.semantics { contentDescription = spoken },
                style = OpenCodeTextStyles.title1.copy(fontSize = 44.sp, lineHeight = 52.sp, fontWeight = FontWeight.SemiBold, fontFamily = OpenCodeFonts.monospace),
                color = OpenCodeTheme.colors.text,
                maxLines = 1,
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Instruction(stringResource(R.string.settings_keydoor_answer))
            OpenCodeTextField(
                value = typed,
                onValueChange = { text ->
                    typed = text.filter(Char::isDigit).take(KeyDoorFeature.ANSWER_LENGTH)
                    if (typed.length == KeyDoorFeature.ANSWER_LENGTH) send(Action.AnswerTyped(typed))
                },
                modifier = Modifier.widthIn(max = 240.dp).fillMaxWidth(),
                label = stringResource(R.string.settings_keydoor_answer_label),
                isError = step.left != null,
                supportingText = step.left?.let { pluralStringResource(R.plurals.settings_keydoor_wrong, it, it) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { send(Action.AnswerTyped(typed)) }),
            )
        }
        OpenCodeSecondaryButton(
            stringResource(R.string.settings_keydoor_scan_instead),
            onClick = { send(Action.ScanInsteadTapped) },
            modifier = Modifier.widthIn(max = 480.dp).fillMaxWidth().padding(top = OpenCodeButtonDefaults.height / 4),
        )
    }
}

@Composable
private fun Instruction(text: String) =
    Text(text, style = OpenCodeTextStyles.subheadline, color = OpenCodeTheme.colors.secondaryText, textAlign = TextAlign.Center)
