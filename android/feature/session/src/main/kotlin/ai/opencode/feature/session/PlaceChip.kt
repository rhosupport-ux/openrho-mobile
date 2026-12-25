package ai.opencode.feature.session

import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.server.ChatPlace
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/**
 * Where a new chat will run, the message box's first line: folder, name, and the computer when more than one
 * is saved, over the real path. A press picks another; the path's own press shows it whole, with Copy.
 */
@Composable
internal fun PlaceChip(place: ChatPlace, onPick: () -> Unit, onCopy: (String) -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    val title = place.title
    val pick = stringResource(R.string.session_draft_project_choose_label)
    Column(modifier.fillMaxWidth()) {
        // The pill is 34 dp high; its target is 48.
        Box(
            Modifier
                .heightIn(min = 48.dp)
                .clip(CircleShape)
                .clickable(role = Role.Button, onClickLabel = pick, onClick = onPick)
                .testTag("place-chip")
                .clearAndSetSemantics { contentDescription = title },
            contentAlignment = Alignment.CenterStart,
        ) {
            Row(
                Modifier
                    // Two lines in large letters fill the target: the pill still keeps off the path.
                    .padding(vertical = 4.dp)
                    .background(if (place.isGone) colors.danger.copy(alpha = 0.12f) else colors.text.copy(alpha = 0.07f), CircleShape)
                    .heightIn(min = 34.dp)
                    .padding(horizontal = 12.dp, vertical = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val ink = if (place.isGone) colors.danger else colors.text
                OpenCodeIcon(if (place.isGone) SFSymbol.ExclamationmarkTriangle else SFSymbol.FolderFill, contentDescription = null, size = 18.dp, tint = ink)
                Text(
                    title,
                    style = OpenCodeTextStyles.subheadline.copy(fontWeight = FontWeight.SemiBold),
                    color = ink,
                    // The warning is a sentence; a name keeps both its ends, the computer's too.
                    maxLines = if (place.isGone) 3 else 1,
                    overflow = if (place.isGone) TextOverflow.Ellipsis else TextOverflow.MiddleEllipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                OpenCodeIcon(SFSymbol.ChevronDown, contentDescription = null, size = 14.dp, tint = colors.secondaryText)
            }
        }
        place.directory?.let { PlacePath(it, onCopy, Modifier.padding(horizontal = 12.dp)) }
    }
}

/** A real path: shortened in the middle, whole with Copy after a press; a hold copies at once. */
@Composable
internal fun PlacePath(path: String, onCopy: (String) -> Unit, modifier: Modifier = Modifier) {
    var whole by remember(path) { mutableStateOf(false) }
    val copy = stringResource(R.string.session_place_copy)
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(
            path,
            style = OpenCodeTextStyles.footnote,
            color = OpenCodeTheme.colors.secondaryText,
            maxLines = if (whole) Int.MAX_VALUE else 1,
            overflow = if (whole) TextOverflow.Clip else TextOverflow.MiddleEllipsis,
            modifier = Modifier
                .weight(1f)
                .combinedClickable(
                    onClickLabel = stringResource(R.string.session_place_whole),
                    onLongClickLabel = copy,
                    onLongClick = { onCopy(path) },
                    onClick = { whole = !whole },
                )
                .padding(bottom = 6.dp)
                .testTag("place-path"),
        )
        if (whole) {
            TextButton(onClick = { onCopy(path) }, modifier = Modifier.testTag("place-copy")) { Text(copy) }
        }
    }
}
