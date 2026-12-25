package ai.opencode.feature.drawer.list

import ai.opencode.core.ui.LoadingBar
import ai.opencode.core.ui.LoadingShapes
import ai.opencode.core.ui.openCodeHairline
import ai.opencode.core.ui.OpenCodeRadius
import ai.opencode.core.ui.OpenCodeSurfaces
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.drawer.ServerSwitchNote
import ai.opencode.feature.drawer.style.DrawerMetrics
import ai.opencode.feature.drawer.style.DrawerTunables
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

// The ghost rows that hold the list while the server picked answers, and the note left after a
// switch went back.

/**
 * A row's place while its server is read for the first time, or while the server picked answers: a
 * bar of a title's length ([LoadingBar]). A hidden drawer's ghosts hold still: no frame ticks for a
 * drawer nobody sees. [waits] is off after a tap, which shows them at once.
 */
@Composable
fun DrawerListGhostCell(index: Int, reducedMotion: Boolean, waits: Boolean, modifier: Modifier = Modifier) {
    Box(
        modifier
            .fillMaxWidth()
            .height(DrawerMetrics.rowHeight + DrawerTunables.rowGap)
            .padding(
                start = DrawerMetrics.rowEdge + DrawerMetrics.textInset,
                end = DrawerMetrics.trailingInset + DrawerMetrics.rowEdge,
                bottom = DrawerTunables.rowGap,
            ),
        contentAlignment = Alignment.CenterStart,
    ) {
        LoadingBar(
            LoadingShapes.lengths[index % LoadingShapes.lengths.size],
            waits = waits,
            reducedMotion = reducedMotion,
            paused = LocalDrawerHidden.current.value,
        )
    }
}

/**
 * The note left after a switch went back on its own, with the way to try again (or pair again, for
 * a sign-in it refused).
 */
@Composable
fun DrawerServerNoteRow(note: ServerSwitchNote, onAction: () -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    val tint = when (note.reason) {
        is ServerSwitchNote.Reason.TimedOut -> colors.secondaryText
        ServerSwitchNote.Reason.Unreachable -> colors.danger
        ServerSwitchNote.Reason.SignInFailed -> colors.warning
    }
    Column(
        modifier
            .padding(horizontal = DrawerMetrics.rowEdge)
            .padding(top = 4.dp, bottom = 8.dp)
            .fillMaxWidth()
            // The desktop card: floating fill, hairline ring, small radius.
            .background(OpenCodeSurfaces.color, RoundedCornerShape(OpenCodeRadius.card))
            .openCodeHairline(RoundedCornerShape(OpenCodeRadius.card))
            .padding(horizontal = 16.dp, vertical = 14.dp)
            .testTag("drawer-server-note"),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            OpenCodeIcon(note.systemImage, contentDescription = null, size = 20.dp, tint = tint)
            Text(
                note.title,
                modifier = Modifier.padding(start = 8.dp),
                style = OpenCodeTextStyles.subheadline.copy(fontWeight = FontWeight.SemiBold),
                color = colors.text,
            )
        }
        Text(
            note.detail,
            modifier = Modifier.padding(start = 28.dp),
            style = OpenCodeTextStyles.footnote,
            color = colors.secondaryText,
        )
        OpenCodePrimaryButton(
            text = note.action,
            onClick = onAction,
            modifier = Modifier
                .padding(start = 28.dp, top = 10.dp)
                .testTag("drawer-server-note-action"),
        )
    }
}
