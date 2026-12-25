package ai.opencode.feature.session

import ai.opencode.core.R as CoreR
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeSecondaryButton
import ai.opencode.core.ui.OpenCodeShape
import ai.opencode.core.ui.OpenCodeSurfaces
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.server.model.PushedBranch
import ai.opencode.server.model.PushedSign
import ai.opencode.server.model.PushedWork
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** What the chat's agent pushed, above the message field once it has stopped (iOS `PushedCard`). */
@Composable
internal fun PushedCard(work: PushedWork, send: (Action) -> Unit, modifier: Modifier = Modifier) {
    var showsAll by rememberSaveable(work.items.firstOrNull()?.sessionID) { mutableStateOf(false) }
    Surface(
        shape = OpenCodeShape.card,
        color = OpenCodeSurfaces.color,
        border = OpenCodeSurfaces.border,
        shadowElevation = OpenCodeSurfaces.raisedShadow,
        modifier = modifier.fillMaxWidth().testTag("session-pushed"),
    ) {
        Box {
            Column(Modifier.padding(start = 16.dp, top = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                for (item in if (showsAll) work.items else work.items.take(1)) PushedRow(item, send)
                if (work.items.size > 1 && !showsAll) {
                    val more = work.items.size - 1
                    Box(
                        Modifier.heightIn(min = 48.dp).clip(OpenCodeShape.control).clickable(role = Role.Button) { showsAll = true },
                        contentAlignment = Alignment.CenterStart,
                    ) {
                        Text(
                            pluralStringResource(R.plurals.session_pushed_more, more, more),
                            style = OpenCodeTextStyles.footnote.copy(fontWeight = FontWeight.Medium),
                            color = OpenCodeTheme.colors.accent,
                        )
                    }
                }
                if (work.access == PushedWork.Access.SignedOut || work.access == PushedWork.Access.NoGitHub) {
                    Text(stringResource(R.string.session_pushed_sign_in), style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.secondaryText)
                }
            }
            val close = stringResource(CoreR.string.common_close)
            Box(
                Modifier.align(Alignment.TopEnd).size(48.dp).clip(OpenCodeShape.circle)
                    .clickable(onClickLabel = close, role = Role.Button) { send(Action.PushedCardClosed) },
                contentAlignment = Alignment.Center,
            ) {
                OpenCodeIcon(SFSymbol.Xmark, contentDescription = close, size = 14.dp, tint = OpenCodeTheme.colors.secondaryText)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PushedRow(item: PushedBranch, send: (Action) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.padding(end = 32.dp).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(item.sign.words), style = OpenCodeTextStyles.footnote.copy(fontWeight = FontWeight.SemiBold), color = item.sign.tint)
            Text(
                item.pull?.title?.ifEmpty { null } ?: if (item.isStraight) stringResource(R.string.session_pushed_straight, item.branch) else item.branch,
                style = OpenCodeTextStyles.callout.copy(fontWeight = FontWeight.Medium),
                color = OpenCodeTheme.colors.text,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                pluralStringResource(R.plurals.session_pushed_changes, item.files, item.repo, item.files, item.additions, item.deletions),
                style = OpenCodeTextStyles.footnote.copy(fontFeatureSettings = "tnum"),
                color = OpenCodeTheme.colors.secondaryText,
            )
        }
        val site = item.site
        val pull = item.pull
        val pullPage = pull?.url
        val newPull = item.page.takeIf { pull == null && !item.isStraight }
        if (site != null || pullPage != null || newPull != null) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (site != null) OpenCodePrimaryButton(stringResource(R.string.session_pushed_open_site), { send(Action.PushedLinkTapped(site)) })
                if (pullPage != null) OpenCodeSecondaryButton(stringResource(R.string.session_pushed_view_pull_request), { send(Action.PushedLinkTapped(pullPage)) })
                if (newPull != null) OpenCodePrimaryButton(stringResource(R.string.session_pushed_open_pull_request), { send(Action.PushedLinkTapped(newPull)) })
            }
        }
    }
}

@get:StringRes
val PushedSign.words: Int
    get() = when (this) {
        PushedSign.Live -> R.string.session_pushed_live
        PushedSign.Merged -> R.string.session_state_merged
        PushedSign.Closed -> R.string.session_pushed_closed
        PushedSign.Draft -> R.string.session_pushed_draft
        PushedSign.Conflict -> R.string.session_pushed_conflict
        PushedSign.ChecksFailed -> R.string.session_pushed_checks_failed
        PushedSign.NeedsWork -> R.string.session_pushed_needs_work
        PushedSign.ChecksRunning -> R.string.session_pushed_checks_running
        PushedSign.Reviewed -> R.string.session_pushed_reviewed
        PushedSign.Open -> R.string.session_state_pull_request_open
        PushedSign.Pushed -> R.string.session_pushed_pushed
    }

private val PushedSign.tint: Color
    @Composable get() = when (this) {
        PushedSign.Live, PushedSign.Merged, PushedSign.Reviewed -> OpenCodeTheme.colors.diffAddedText
        PushedSign.Conflict, PushedSign.ChecksFailed, PushedSign.NeedsWork -> OpenCodeTheme.colors.warning
        PushedSign.Closed -> OpenCodeTheme.colors.danger
        PushedSign.Draft, PushedSign.ChecksRunning, PushedSign.Open, PushedSign.Pushed -> OpenCodeTheme.colors.secondaryText
    }
