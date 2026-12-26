// OpenRho origin: new file for the thumbs under an answer.
package ai.opencode.feature.session

import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.collectState
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeSecondaryButton
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.composer.OpenCodeBottomSheet
import ai.opencode.feature.session.AnswerVoteFeature.Action
import ai.opencode.feature.session.AnswerVoteFeature.Sending
import ai.opencode.feature.transcript.R as TranscriptR
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AnswerVoteView(store: StoreOf<AnswerVoteFeature.State, Action>, onClose: () -> Unit) {
    val state by store.collectState()
    OpenCodeBottomSheet(
        onDismissRequest = onClose,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        modifier = Modifier.imePadding().testTag("answer-vote"),
    ) {
        AnswerVoteContent(state, store::send)
    }
}

@Composable
internal fun AnswerVoteContent(state: AnswerVoteFeature.State, send: (Action) -> Unit) {
    val colors = OpenCodeTheme.colors
    val isSending = state.sending == Sending.Underway
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text(
            stringResource(TranscriptR.string.transcript_vote_down),
            Modifier.semantics { heading() },
            style = OpenCodeTextStyles.title3,
            color = colors.text,
        )
        OpenCodeTextField(
            value = state.reason,
            onValueChange = { send(Action.ReasonChanged(it)) },
            modifier = Modifier.fillMaxWidth().testTag("answer-vote-reason"),
            label = stringResource(R.string.session_vote_why),
            enabled = !isSending,
            maxLines = 4,
        )
        val model = state.model
        if (model != null && state.sending != Sending.Sent) {
            if (state.answerFits) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .toggleable(value = state.includesAnswer, enabled = !isSending, role = Role.Switch, onValueChange = { send(Action.IncludeChanged(it)) })
                        .testTag("answer-vote-include"),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(stringResource(R.string.session_vote_include), Modifier.weight(1f), style = OpenCodeTextStyles.body, color = colors.text)
                    Switch(checked = state.includesAnswer, onCheckedChange = null, enabled = !isSending)
                }
            } else {
                Text(stringResource(R.string.session_vote_too_long), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
            }
            Text(stringResource(R.string.session_vote_consent, model.name), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
        }
        val said = when (state.sending) {
            Sending.Sent -> R.string.session_vote_sent
            Sending.Failed -> R.string.session_vote_failed
            Sending.Idle, Sending.Underway -> null
        }
        said?.let {
            Text(
                stringResource(it),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                style = OpenCodeTextStyles.footnote,
                color = if (state.sending == Sending.Failed) colors.danger else colors.text,
            )
        }
        OpenCodePrimaryButton(
            text = stringResource(R.string.session_vote_retry),
            onClick = { send(Action.TryAgainTapped) },
            modifier = Modifier.fillMaxWidth().testTag("answer-vote-retry"),
        )
        if (model != null && state.sending != Sending.Sent) {
            OpenCodeSecondaryButton(
                text = stringResource(if (isSending) R.string.session_report_sending else R.string.session_vote_send),
                onClick = { send(Action.SendTapped) },
                modifier = Modifier.fillMaxWidth().testTag("answer-vote-send"),
                enabled = state.canSend,
            )
        }
    }
}
