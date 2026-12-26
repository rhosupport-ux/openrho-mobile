package ai.opencode.feature.session

import ai.opencode.core.ui.Button
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeShape
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.media.DiffPreviewLines
import ai.opencode.server.model.OpenCodeToolCall
import ai.opencode.server.model.OpenCodeTranscriptItem
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe

/** One file the thread changed, with every change to it in order. */
internal data class ChangedFile(val path: String, val lines: List<DiffPreviewLines.Line>) {
    val added: Int get() = lines.count { it.kind == DiffPreviewLines.Kind.Added }
    val removed: Int get() = lines.count { it.kind == DiffPreviewLines.Kind.Removed }
}

/** The files the loaded thread changed, in the order it first touched them. A change that failed is none. */
internal fun changedFiles(items: List<OpenCodeTranscriptItem>): List<ChangedFile> {
    val files = LinkedHashMap<String, MutableList<DiffPreviewLines.Line>>()
    for (item in items) {
        val call = (item as? OpenCodeTranscriptItem.Tool)?.call ?: continue
        if (call.status != OpenCodeToolCall.Status.Completed) continue
        val changes = call.fileChanges
        if (changes.isNotEmpty()) {
            for (change in changes) {
                files.getOrPut(change.path) { mutableListOf() } += change.patch?.let { DiffPreviewLines.lines(it, limit = Int.MAX_VALUE) }.orEmpty()
            }
            continue
        }
        if (!call.isEdit) continue
        val input = call.input.obj
        val path = input?.get("filePath")?.string ?: input?.get("path")?.string ?: continue
        val old = input?.get("oldString")?.string
        val new = input?.get("newString")?.string
        val written = input?.get("content")?.string
        files.getOrPut(path) { mutableListOf() } += when {
            old != null && new != null -> DiffPreviewLines.replacement(old, new)
            written != null -> written.trimEnd('\n').split("\n").map { DiffPreviewLines.Line(DiffPreviewLines.Kind.Added, "+$it") }
            else -> emptyList()
        }
    }
    return files.map { ChangedFile(it.key, it.value) }
}

/** “Changes · 3” above the box once the thread has changed files; it opens them, closed, one tap for each diff. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SessionChangesButton(store: StoreOf<SessionFeature.State, SessionFeature.Action>, modifier: Modifier = Modifier) {
    val items by store.observe { it.items }
    val files = remember(items) { changedFiles(items) }
    if (files.isEmpty()) return
    var open by remember { mutableStateOf(false) }
    val words = stringResource(R.string.session_changes_count, files.size)
    Box(modifier.fillMaxWidth().padding(horizontal = 12.dp), contentAlignment = Alignment.CenterEnd) {
        Button(onClick = { open = true }, modifier = Modifier.heightIn(min = 48.dp), shape = OpenCodeShape.capsule) { Text(words) }
    }
    if (!open) return
    ModalBottomSheet(onDismissRequest = { open = false }) {
        var shown by remember { mutableStateOf<String?>(null) }
        Text(
            stringResource(R.string.session_changes_title), style = OpenCodeTextStyles.title3, color = OpenCodeTheme.colors.text,
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp).semantics { heading() },
        )
        LazyColumn(Modifier.fillMaxWidth()) {
            items(files, key = { it.path }) { file ->
                ChangedFileRow(file, expanded = shown == file.path) { shown = file.path.takeIf { it != shown } }
            }
        }
    }
}

@Composable
private fun ChangedFileRow(file: ChangedFile, expanded: Boolean, onToggle: () -> Unit) {
    val colors = OpenCodeTheme.colors
    val green = if (colors.isDark) Color(0xFF8DE4AB) else Color(0xFF13703B)
    val state = stringResource(if (expanded) R.string.session_changes_shown else R.string.session_changes_hidden)
    Column(Modifier.fillMaxWidth()) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(role = Role.Button, onClick = onToggle)
                .semantics { stateDescription = state }.padding(horizontal = 20.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                file.path.substringAfterLast('/'), style = OpenCodeTextStyles.body, color = colors.text,
                modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
            )
            if (file.added > 0) Text("+${file.added}", style = OpenCodeTextStyles.footnote, color = green)
            if (file.removed > 0) Text("-${file.removed}", style = OpenCodeTextStyles.footnote, color = colors.destructive)
            OpenCodeIcon(if (expanded) "chevron.down" else "chevron.right", contentDescription = null, size = 14.dp, tint = colors.tertiaryText)
        }
        if (expanded) Column(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 6.dp)) {
            Text(file.path, style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
            for (line in file.lines.take(SHOWN_LINES)) {
                Text(
                    line.text, style = OpenCodeTextStyles.footnote.copy(fontFamily = FontFamily.Monospace), softWrap = false,
                    color = when (line.kind) {
                        DiffPreviewLines.Kind.Added -> green
                        DiffPreviewLines.Kind.Removed -> colors.destructive
                        else -> colors.secondaryText
                    },
                )
            }
            if (file.lines.size > SHOWN_LINES) Text("…", style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
        }
    }
}

private const val SHOWN_LINES = 400
