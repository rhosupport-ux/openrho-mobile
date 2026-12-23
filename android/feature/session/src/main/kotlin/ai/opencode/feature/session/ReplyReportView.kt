// OpenRho origin: new file for Report This Reply.
package ai.opencode.feature.session

import ai.opencode.core.R as CoreR
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.collectState
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.composer.OpenCodeBottomSheet
import ai.opencode.feature.composer.RequestOptionRow
import ai.opencode.feature.transcript.R as TranscriptR
import ai.opencode.server.rhobear.ReplyReport
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** What leaves the phone is on screen before Send: the reply (cut as it is sent), the model and the person's own line. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReplyReportView(store: StoreOf<ReplyReportFeature.State, ReplyReportFeature.Action>, onClose: () -> Unit) {
    val state by store.collectState()
    // While it sends the sheet stays, so the answer, or that none came, is always seen.
    val sheetState = rememberModalBottomSheetState(
        skipPartiallyExpanded = true,
        confirmValueChange = { it != SheetValue.Hidden || !store.state.isSending },
    )
    OpenCodeBottomSheet(
        onDismissRequest = { if (!store.state.isSending) onClose() },
        sheetState = sheetState,
        modifier = Modifier.imePadding().testTag("reply-report"),
    ) {
        ReplyReportContent(state, onClose, store::send)
    }
}

@Composable
internal fun ReplyReportContent(state: ReplyReportFeature.State, onClose: () -> Unit, send: (ReplyReportFeature.Action) -> Unit) {
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        val reference = state.reference
        if (reference == null) Form(state, onClose, send) else Sent(reference, onClose)
    }
}

@Composable
private fun Title(text: String) =
    Text(text, Modifier.semantics { heading() }, style = OpenCodeTextStyles.title3, color = OpenCodeTheme.colors.text)

@Composable
private fun Form(state: ReplyReportFeature.State, onClose: () -> Unit, send: (ReplyReportFeature.Action) -> Unit) {
    val colors = OpenCodeTheme.colors
    Title(stringResource(TranscriptR.string.transcript_reply_report))
    Column(Modifier.selectableGroup()) {
        for (reason in ReplyReport.Reason.entries) {
            RequestOptionRow(
                title = stringResource(reason.title),
                description = null,
                selected = state.reason == reason,
                multiple = false,
                enabled = !state.isSending,
            ) { send(ReplyReportFeature.Action.ReasonPicked(reason)) }
        }
    }
    OpenCodeTextField(
        value = state.note,
        onValueChange = { send(ReplyReportFeature.Action.NoteChanged(it)) },
        modifier = Modifier.fillMaxWidth().testTag("reply-report-note"),
        label = stringResource(R.string.session_report_note),
        enabled = !state.isSending,
        maxLines = 4,
    )
    Text(stringResource(R.string.session_report_sends), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
    Column(
        Modifier
            .fillMaxWidth()
            .background(colors.groupedCard, RoundedCornerShape(12.dp))
            .border(1.dp, colors.border, RoundedCornerShape(12.dp))
            .heightIn(max = 180.dp)
            .verticalScroll(rememberScrollState())
            .padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(ReplyReport.TARGET, style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
        state.model?.let {
            Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.session_sheet_model), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
                Text(it, Modifier.testTag("reply-report-model"), style = OpenCodeTextStyles.footnote, color = colors.text)
            }
        }
        Text(state.sentReply, Modifier.testTag("reply-report-preview"), style = OpenCodeTextStyles.footnote, color = colors.text)
    }
    Text(stringResource(R.string.session_report_honest), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
    if (state.failed) {
        Text(
            stringResource(R.string.session_report_failed),
            Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            style = OpenCodeTextStyles.footnote,
            color = colors.danger,
        )
    }
    OpenCodePrimaryButton(
        text = stringResource(if (state.isSending) R.string.session_report_sending else CoreR.string.common_send),
        onClick = { send(ReplyReportFeature.Action.SendTapped) },
        modifier = Modifier.fillMaxWidth().testTag("reply-report-send"),
        enabled = state.canSend,
    )
    TextButton(onClick = onClose, modifier = Modifier.fillMaxWidth(), enabled = !state.isSending) { Text(stringResource(CoreR.string.common_cancel)) }
}

@Composable
private fun Sent(reference: String, onClose: () -> Unit) {
    Title(stringResource(TranscriptR.string.transcript_reply_report))
    Text(
        stringResource(R.string.session_report_sent_message, reference),
        Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        style = OpenCodeTextStyles.body,
        color = OpenCodeTheme.colors.text,
    )
    OpenCodePrimaryButton(text = stringResource(CoreR.string.common_done), onClick = onClose, modifier = Modifier.fillMaxWidth().testTag("reply-report-done"))
}

private val ReplyReport.Reason.title: Int
    get() = when (this) {
        ReplyReport.Reason.SexualMinor -> R.string.session_report_reason_minor
        ReplyReport.Reason.Hate -> R.string.session_report_reason_hate
        ReplyReport.Reason.SexualOrViolent -> R.string.session_report_reason_violent
        ReplyReport.Reason.Dangerous -> R.string.session_report_reason_dangerous
        ReplyReport.Reason.SomethingElse -> R.string.session_report_reason_other
    }
