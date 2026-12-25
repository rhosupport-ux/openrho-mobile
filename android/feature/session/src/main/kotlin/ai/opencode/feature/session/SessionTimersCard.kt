// OpenRho origin: new file, iOS `SessionTimersCard.swift`.
package ai.opencode.feature.session

import ai.opencode.core.R as CoreR
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.server.model.SessionTimer
import android.text.format.DateFormat
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** The timers this session set, on its sheet: what, when next, Pause and Delete. */
@Composable
internal fun SessionTimersCard(timers: List<SessionTimer>, modifier: Modifier, onPause: (SessionTimer) -> Unit, onDelete: (SessionTimer) -> Unit) {
    val colors = OpenCodeTheme.colors
    Column(modifier.fillMaxWidth().testTag("session-sheet-timers").padding(start = 16.dp)) {
        Text(
            stringResource(R.string.session_timers),
            Modifier.heightIn(min = 40.dp).wrapContentHeight().semantics { heading() },
            style = OpenCodeTextStyles.callout, color = colors.secondaryText,
        )
        for (timer in timers) {
            HorizontalDivider()
            Row(Modifier.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}) {
                    Text(timer.name, style = OpenCodeTextStyles.callout, color = colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(timerLine(timer), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
                    if (timer.lastRunFailed) Text(stringResource(R.string.session_timers_last_failed), style = OpenCodeTextStyles.footnote, color = colors.danger)
                }
                TimerMenu(timer, onPause, onDelete)
            }
        }
    }
}

@Composable
private fun TimerMenu(timer: SessionTimer, onPause: (SessionTimer) -> Unit, onDelete: (SessionTimer) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    var isDeleting by remember { mutableStateOf(false) }
    Box {
        IconButton({ isOpen = true }, Modifier.testTag("session-timer-${timer.id}")) {
            OpenCodeIcon(SFSymbol.Ellipsis, contentDescription = stringResource(R.string.session_timers_options, timer.name), size = 20.dp, tint = OpenCodeTheme.colors.secondaryText)
        }
        DropdownMenu(expanded = isOpen, onDismissRequest = { isOpen = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(if (timer.isPaused) R.string.session_timers_resume else R.string.session_timers_pause)) },
                onClick = { isOpen = false; onPause(timer) },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.session_timers_delete), color = OpenCodeTheme.colors.destructive) },
                onClick = { isOpen = false; isDeleting = true },
            )
        }
    }
    if (isDeleting) {
        OpenCodeAlertDialog(
            onDismissRequest = { isDeleting = false },
            title = { Text(stringResource(R.string.session_timers_delete_title)) },
            text = { Text(timer.name) },
            confirmButton = {
                TextButton({ isDeleting = false; onDelete(timer) }, Modifier.testTag("session-timer-delete")) {
                    Text(stringResource(CoreR.string.common_delete), color = OpenCodeTheme.colors.destructive)
                }
            },
            dismissButton = { TextButton({ isDeleting = false }) { Text(stringResource(CoreR.string.common_cancel)) } },
        )
    }
}

/** "Every 5 minutes · Next: 4:00 PM". Without a time of its own it says what it waits for. */
@Composable
private fun timerLine(timer: SessionTimer): String {
    if (timer.isPaused) return stringResource(R.string.session_timers_paused)
    if (timer.trigger.type == "event") return stringResource(R.string.session_timers_waits, timer.trigger.event.orEmpty())
    return listOfNotNull(
        timer.trigger.every?.let { stringResource(R.string.session_timers_every, it) },
        timer.next?.let { stringResource(R.string.session_timers_next, timerTime(it)) },
    ).joinToString(" · ")
}

/** "4:00 PM" today, "Dec 25, 4:00 PM" on another day. */
internal fun timerTime(at: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault(), locale: Locale = Locale.getDefault()): String {
    val time = at.atZone(zone)
    val skeleton = if (time.toLocalDate() == now.atZone(zone).toLocalDate()) "jmm" else "MMMdjmm"
    return DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, skeleton), locale).format(time)
}
