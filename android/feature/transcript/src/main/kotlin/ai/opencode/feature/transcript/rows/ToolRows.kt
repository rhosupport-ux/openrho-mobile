package ai.opencode.feature.transcript.rows

import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.clipToBounds
import ai.opencode.core.R as CoreR
import ai.opencode.core.motion.HouseMotion
import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.feature.transcript.list.LocalTranscriptTimelinePaused
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.graphics.Brush
import ai.opencode.core.sharing.TranscriptVerbosity
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeIconSize
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.RollingNumber
import ai.opencode.feature.media.AgentFileCards
import ai.opencode.feature.media.DiffPreview
import ai.opencode.feature.media.DiffPreviewLines
import ai.opencode.feature.media.TranscriptImagePreview
import ai.opencode.feature.media.TranscriptMetrics
import ai.opencode.feature.media.mcpapp.McpAppView
import ai.opencode.feature.transcript.InlineRowMetrics
import ai.opencode.feature.transcript.LocalTranscriptRowContext
import ai.opencode.feature.transcript.R
import ai.opencode.feature.transcript.TranscriptAction
import ai.opencode.feature.transcript.TranscriptDisclosureState
import ai.opencode.feature.transcript.TranscriptEntry
import ai.opencode.feature.transcript.TranscriptSubagent
import ai.opencode.feature.transcript.markdown.rememberMarkdownBlocks
import ai.opencode.feature.transcript.markdown.ui.BandClock
import ai.opencode.feature.transcript.markdown.ui.DisclosedContent
import ai.opencode.feature.transcript.markdown.ui.DisclosedTransition
import ai.opencode.feature.transcript.markdown.ui.LocalMarkdownSecondary
import ai.opencode.feature.transcript.markdown.ui.MarkdownBlocksView
import ai.opencode.feature.transcript.markdown.ui.TranscriptBand
import ai.opencode.feature.transcript.user.TranscriptDragPayload
import ai.opencode.feature.transcript.user.transcriptDragSource
import ai.opencode.server.model.AgentDisplayName
import ai.opencode.server.model.OpenCodeQuestion
import ai.opencode.server.model.OpenCodeToolCall
import ai.opencode.server.model.OpenCodeTranscriptItem
import ai.opencode.server.model.TranscriptNoticeKind
import ai.opencode.server.model.nonEmpty
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.expandVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.delay

private val Kind = TranscriptDisclosureState.Kind.Tools

private fun OpenCodeToolCall.isSubagent(): Boolean = name == "subagent" || name == "task"

private fun OpenCodeToolCall.isRunningOrStreaming(): Boolean =
    status == OpenCodeToolCall.Status.Running || status == OpenCodeToolCall.Status.Streaming

/** House organic glow, drawn behind the existing tile content and owned by its waiting state. */
@Composable
private fun Modifier.agentThinkingGlow(active: Boolean, identity: String): Modifier {
    val reduced = rememberReduceMotion()
    val paused = LocalTranscriptTimelinePaused.current
    if (!active || reduced || paused) return this
    var phase by remember(identity) { mutableFloatStateOf(0f) }
    LaunchedEffect(identity) {
        var start: Long? = null
        while (true) {
            withFrameMillis { frame ->
                val origin = start ?: frame.also { start = it }
                phase = ((frame - origin) % HouseMotion.durationGlow).toFloat() / HouseMotion.durationGlow
            }
        }
    }
    // Same state dots and accent as rhobear-design tokens.css at the motion pin.
    val hues = listOf(Color(0xFF3D8FD6), Color(0xFF2FBF86), Color(0xFFE0A72E), Color(0xFFD9606A), Color(0xFF6D5BD0))
    val centers = listOf(Offset(.25f, .25f), Offset(.25f, .70f), Offset(.70f, .30f), Offset(.65f, .65f), Offset(.80f, .85f))
    return drawBehind {
        val t = HouseMotion.easeInout.transform(phase)
        val opacity = .55f * minOf(1f, t / .25f, (1f - t) / .23f).coerceAtLeast(0f)
        val travel = -.63f + 1.26f * t
        val radius = maxOf(size.width * .28f, size.height * .28f) + HouseMotion.blurXl.dp.toPx()
        for ((index, hue) in hues.withIndex()) {
            val point = centers[index]
            val center = Offset(size.width * (point.x + travel), size.height * (point.y + travel))
            drawCircle(
                brush = Brush.radialGradient(listOf(hue.copy(alpha = opacity), hue.copy(alpha = 0f)), center, radius),
                radius = radius,
                center = center,
            )
        }
    }
}

// Tool rows

/** iOS `toolView(id:call:)`: a lone subagent card or an answered question; other tools only show in groups. */
@Composable
internal fun ToolView(entry: TranscriptEntry, id: String, call: OpenCodeToolCall, subagents: Map<String, TranscriptSubagent>) {
    if (call.isSubagent()) {
        SubagentToolView(call, subagents)
    } else {
        val questions = call.questions ?: return
        InlineQuestionView(entry, id, call, questions)
    }
}

/**
 * iOS `subagentToolView`: like the desktop card, the glyph alone says this subagent is working;
 * the session's own “Working…” line stays the main run's. Opens the child when it's known.
 */
@Composable
internal fun SubagentToolView(call: OpenCodeToolCall, subagents: Map<String, TranscriptSubagent>, modifier: Modifier = Modifier) {
    val context = LocalTranscriptRowContext.current
    val colors = OpenCodeTheme.colors
    val childID = call.metadata["sessionID"]?.string
    val child = childID?.let { subagents[it] }
    val isKnown = child?.isKnown == true
    val name = AgentDisplayName.of(child?.agent ?: call.input.obj?.get("agent")?.string) ?: TranscriptNoticeKind.Source.Subagent.title
    val running = call.isRunningOrStreaming() || child?.isRunning == true
    val failed = call.status == OpenCodeToolCall.Status.Error
    val phase = when {
        failed -> AgentGlyphState.Phase.Failed
        running -> if (call.status == OpenCodeToolCall.Status.Streaming || childID == null) AgentGlyphState.Phase.Spawning else AgentGlyphState.Phase.Running
        else -> AgentGlyphState.Phase.Done
    }
    val shape = RoundedCornerShape(TranscriptMetrics.cardCornerRadius)
    val failedLabel = stringResource(R.string.transcript_tool_failed)
    val runningLabel = stringResource(R.string.transcript_tool_running)
    val completedLabel = stringResource(R.string.transcript_tool_completed)
    Row(
        modifier
            .fillMaxWidth()
            .heightIn(min = TranscriptMetrics.minimumHitSide)
            .clip(shape)
            .background(colors.userBubble)
            .agentThinkingGlow(running && !failed && child?.needsInput != true, call.callID)
            .clickable(enabled = isKnown, role = Role.Button, onClickLabel = if (isKnown) stringResource(R.string.transcript_subagent_open_click_label) else null) {
                if (childID != null) context.send(TranscriptAction.SubagentTapped(childID))
            }
            .semantics(mergeDescendants = true) {
                stateDescription = if (failed) failedLabel else if (running) runningLabel else completedLabel
            }
            .padding(12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Box(Modifier.width(18.dp).heightIn(min = 20.dp), contentAlignment = Alignment.Center) {
            AgentActivityGlyph(AgentGlyphState(childID, phase, needsInput = child?.needsInput == true), Modifier.clearAndSetSemantics {})
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(TranscriptMetrics.compact)) {
            Text(name, style = OpenCodeTextStyles.subheadline.copy(fontWeight = FontWeight.Medium), color = colors.text)
            (child?.title ?: call.input.obj?.get("description")?.string)?.let {
                Text(it, style = OpenCodeTextStyles.subheadline, color = colors.secondaryText)
            }
            if (failed) {
                Text(failedLabel, style = OpenCodeTextStyles.caption1.copy(fontWeight = FontWeight.Medium), color = colors.danger)
            }
        }
        if (isKnown) {
            OpenCodeIcon("chevron.right", contentDescription = null, Modifier.align(Alignment.CenterVertically), size = 14.dp, tint = colors.tertiaryText)
        }
    }
}

// Used N

/** The collapsed Used N header: “Used 12 tools”, or a red “· 1 failed” (iOS `InlineToolGroupHeaderLabel`). */
@Composable
private fun InlineToolGroupHeaderLabel(header: InlineToolGroupHeader, expanded: Boolean, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    val style = TranscriptFonts.metaFont().copy(fontFeatureSettings = "tnum")
    val failedCount = stringResource(R.string.transcript_tool_group_failed_count, header.failed)
    if (isAccessibilityTextSize()) {
        val text = buildAnnotatedString {
            withStyle(SpanStyle(color = colors.secondaryText)) { append(header.title) }
            header.detail?.let { withStyle(SpanStyle(color = colors.tertiaryText)) { append(" $it") } }
            if (header.failed > 0) withStyle(SpanStyle(color = colors.danger)) { append(" · $failedCount") }
            header.cue?.let { withStyle(SpanStyle(color = colors.secondaryText)) { append(" · $it") } }
        }
        Text(text, modifier, style = style)
    } else {
        // Top-aligned, not by baseline: the pieces share one style, so their baselines already
        // agree (RollingNumber's canvas rounds its ascender up, under a pixel). Baseline alignment
        // queried RollingNumber's alignment lines during measure while it swapped its subtree
        // (canvas ↔ crossfaded text on lifecycle and fit changes), which crashes compose-ui
        // 1.12.1 with "LayoutNode N not found in RectList" (b/549552303, fixed in 1.13.0-beta01;
        // found against a live server). Restore alignByBaseline once Compose is on 1.13.
        Row(modifier) {
            // RollingNumber falls back to plain text when it doesn't fit (iOS `ViewThatFits`).
            RollingNumber(header.title, Modifier.inlineRowPulse(header.isRunning), style = style, color = colors.secondaryText)
            header.detail?.let {
                Text(
                    it,
                    Modifier.weight(1f, fill = false).padding(start = 6.dp),
                    style = style,
                    color = colors.tertiaryText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (header.failed > 0) {
                RollingNumber(" · $failedCount", style = style, color = colors.danger)
            }
            header.cue?.let {
                Text(" · $it", style = style, color = colors.secondaryText, maxLines = 1, softWrap = false)
            }
            DisclosureChevron(expanded, Modifier.align(Alignment.CenterVertically).padding(start = 4.dp))
        }
    }
}

/** The desktop's disclosure chevron. */
@Composable
fun DisclosureChevron(expanded: Boolean, modifier: Modifier = Modifier) {
    val reducedMotion = rememberReduceMotion()
    val rotation by animateFloatAsState(
        if (!reducedMotion && expanded) 90f else 0f,
        if (reducedMotion) snap() else DisclosureMotion.animation(expanded),
        label = "ToolGroupChevron",
    )
    OpenCodeIcon(
        if (reducedMotion && expanded) "chevron.down" else "chevron.right",
        contentDescription = null,
        modifier = modifier.graphicsLayer { rotationZ = rotation },
        size = 16.dp,
        tint = OpenCodeTheme.colors.tertiaryText,
    )
}

/**
 * iOS `inlineToolGroupView`: “Used 12 tools”, opening to one row per tool on the band code and
 * tables use. Grouping, notices and counting are unchanged. [key] is the row's identity, so the
 * group stays open when a member joins ahead of its first one.
 */
@Composable
internal fun InlineToolGroupView(entry: TranscriptEntry, key: String, items: List<OpenCodeTranscriptItem>, subagents: Map<String, TranscriptSubagent>, isRunningTurn: Boolean) {
    val context = LocalTranscriptRowContext.current
    val tools = remember(items) { InlineToolRow.flattened(items) }
    val disclosure = context.disclosure
    val groupStartsOpen = when (disclosure.verbosity) {
        TranscriptVerbosity.Low -> false
        TranscriptVerbosity.Medium -> isRunningTurn
        TranscriptVerbosity.High -> true
    }
    val images = entry.toolImageAttachments
    val header = InlineToolGroupHeader(tools)
    val rows = InlineToolRow.rows(tools)
    val thought = rows.singleOrNull()?.takeIf { it.kind is InlineToolRow.Kind.Thought }
    // A lone thought's header is its row, and its group opens with it so it is still open once tools join it.
    val isExpanded = if (thought != null) {
        disclosure.isOpen(Kind, thought.id, thought.startsOpen(disclosure.verbosity, disclosure.thinking))
    } else {
        disclosure.isOpen(TranscriptDisclosureState.Kind.ToolGroups, key, groupStartsOpen)
    }
    val toggle: () -> Unit = {
        if (thought != null) {
            disclosure.setOpen(TranscriptDisclosureState.Kind.ToolGroups, key, !isExpanded)
            disclosure.toggle(Kind, thought.id, entry.id, crossFades = true, startsOpen = thought.startsOpen(disclosure.verbosity, disclosure.thinking))
        } else {
            disclosure.toggle(TranscriptDisclosureState.Kind.ToolGroups, key, entry.id, crossFades = true, startsOpen = groupStartsOpen)
        }
    }
    val expandedLabel = stringResource(R.string.transcript_expanded)
    val collapsedLabel = stringResource(R.string.transcript_collapsed)
    val toolImageLabel = stringResource(R.string.transcript_tool_image)
    // At High every row stands open as before. Otherwise the calm lines, and at Medium with no header over them.
    val calm = remember(tools) { StepLine.of(tools) }
    val showsLines = disclosure.verbosity == TranscriptVerbosity.Medium && thought == null
    Column {
        if (!showsLines) InlineToolGroupHeaderLabel(
            header,
            isExpanded,
            Modifier
                .fillMaxWidth()
                .rowHitTarget(
                    target = Modifier
                        .rowClickable(onClick = toggle)
                        .clearAndSetSemantics {
                            contentDescription = header.spoken
                            stateDescription = if (isExpanded) expandedLabel else collapsedLabel
                            role = Role.Button
                            onClick { toggle(); true }
                        },
                ),
        )
        if (images.isNotEmpty()) {
            ToolImageMosaic(images, Modifier.padding(top = TranscriptMetrics.clustered)) { id ->
                TranscriptImagePreview.fromAttachments(images, id, toolImageLabel, context.server)?.let { context.send(TranscriptAction.PreviewImage(it)) }
            }
        }
        val server = context.server
        val sessionID = context.sessionID
        if (server != null && sessionID != null) {
            for (call in entry.toolCalls) {
                for ((row, app) in call.mcpApps) {
                    key(call.callID, row) {
                        McpAppView(
                            app, server, context.directory, sessionID,
                            onOpenLink = { context.send(TranscriptAction.LinkTapped(it)) },
                            Modifier.padding(top = TranscriptMetrics.clustered),
                        )
                    }
                }
            }
        }
        val videos = entry.toolVideoReferences
        if (videos.isNotEmpty()) AgentFileCards(videos, onOpen = { context.send(TranscriptAction.OpenFile(it)) })
        val lines = @Composable {
            Column {
                if (disclosure.verbosity == TranscriptVerbosity.High || thought != null) {
                    for (row in rows) InlineToolRowView(entry, row, subagents, isAlone = thought != null)
                } else {
                    for (item in calm) {
                        when (item) {
                            is CalmItem.Step -> key(item.line.id) { CalmStepView(entry, item.line) }
                            is CalmItem.Row -> key(item.row.id) { InlineToolRowView(entry, item.row, subagents, isAlone = false) }
                        }
                    }
                }
            }
        }
        if (showsLines) lines() else DisclosedBand(isExpanded) { lines() }
    }
}

@Composable
private fun InlineToolRowView(entry: TranscriptEntry, row: InlineToolRow, subagents: Map<String, TranscriptSubagent>, isAlone: Boolean) {
    when (val kind = row.kind) {
        // The subagent card stays a card, in the band.
        is InlineToolRow.Kind.Tool if kind.call.isSubagent() ->
            SubagentToolView(kind.call, subagents, Modifier.padding(vertical = InlineRowMetrics.rowPadding))
        is InlineToolRow.Kind.Notice -> InlineRowLabel(row, Modifier.semantics(mergeDescendants = true) {})
        is InlineToolRow.Kind.Tool -> InlineRowDisclosure(entry, row, listOf(row.id to kind.call))
        is InlineToolRow.Kind.Reads -> InlineRowDisclosure(entry, row, row.memberIDs.zip(kind.calls))
        is InlineToolRow.Kind.Thought -> InlineRowDisclosure(entry, row, emptyList(), thought = kind, isAlone = isAlone)
    }
}

/** The running thought under the Working line, its header: the newest words as they come. */
@Composable
fun LiveThoughtView(thought: OpenCodeTranscriptItem.Reasoning, modifier: Modifier = Modifier) {
    TranscriptBand(modifier, verticalPadding = InlineRowMetrics.bandPadding) {
        ThoughtBody(thought.id, InlineToolRow.Kind.Thought(thought.text, inProgress = true, isSummary = thought.isSummary), Modifier.padding(vertical = TranscriptMetrics.compact))
    }
}

/**
 * The newest words of a thought on its way, three lines of them, under the Working line. They come
 * and go with the thought; a tap opens all of it.
 */
@Composable
fun ThoughtPeek(thought: OpenCodeTranscriptItem.Reasoning, onOpen: () -> Unit) {
    val words = thoughtTail(thought.text)
    if (words.isEmpty()) return
    val style = OpenCodeTextStyles.subheadline
    val height = with(LocalDensity.current) { style.lineHeight.toDp() * 3 }
    Box(
        Modifier
            .fillMaxWidth()
            // The words change too fast to be read out; the line itself opens them.
            .clearAndSetSemantics {}
            .clickable(interactionSource = null, indication = null, onClick = onOpen)
            .heightIn(max = height)
            .clipToBounds()
            // The oldest line leaves softly.
            .graphicsLayer(compositingStrategy = CompositingStrategy.Offscreen)
            .drawWithContent {
                drawContent()
                drawRect(Brush.verticalGradient(0f to Color.Black.copy(alpha = .25f), 1f / 3 to Color.Black), blendMode = BlendMode.DstIn)
            },
    ) {
        Text(
            words,
            Modifier.fillMaxWidth().wrapContentHeight(Alignment.Bottom, unbounded = true),
            style = style,
            color = OpenCodeTheme.colors.tertiaryText,
        )
    }
}

/** The last words of a thought, without the Markdown marks that mean nothing in three lines. */
internal fun thoughtTail(text: String): String {
    val plain = text.trim().replace("**", "").replace("`", "").replace(Regex("(?m)^#+ +"), "").replace(Regex("\n{2,}"), "\n")
    if (plain.length <= 400) return plain
    val tail = plain.takeLast(400)
    return tail.drop(tail.indexOfFirst(Char::isWhitespace).coerceAtLeast(0)).trim()
}

@Composable
private fun ThoughtBody(id: String, thought: InlineToolRow.Kind.Thought, modifier: Modifier = Modifier) {
    val body = InlineToolRow.thoughtBody(thought.text, thought.inProgress)
    val colors = OpenCodeTheme.colors
    if (body.isEmpty()) {
        if (thought.inProgress) return
        Text(stringResource(R.string.transcript_thought_not_shared), modifier.fillMaxWidth(), style = OpenCodeTextStyles.subheadline, color = colors.secondaryText)
        return
    }
    val blocks = rememberMarkdownBlocks(id, body, isStreaming = thought.inProgress)
    val scroll = rememberScrollState()
    // While it runs its newest words stay in view, until the reader scrolls back.
    var follows by remember(id) { mutableStateOf(true) }
    LaunchedEffect(scroll.isScrollInProgress) { if (scroll.isScrollInProgress) follows = !scroll.canScrollForward }
    LaunchedEffect(scroll.maxValue, thought.inProgress) { if (thought.inProgress && follows) scroll.scrollTo(scroll.maxValue) }
    val send = LocalTranscriptRowContext.current.send
    Column(modifier.fillMaxWidth()) {
        if (thought.isSummary) {
            Text(
                stringResource(R.string.transcript_thought_summary),
                Modifier.padding(bottom = TranscriptMetrics.clustered),
                style = OpenCodeTextStyles.caption1,
                color = colors.tertiaryText,
            )
        }
        Box(Modifier.heightIn(max = THOUGHT_MAX_HEIGHT).verticalScroll(scroll)) {
            CompositionLocalProvider(LocalContentColor provides colors.secondaryText, LocalMarkdownSecondary provides true) {
                MarkdownBlocksView(blocks, Modifier.fillMaxWidth(), revealItem = null)
            }
        }
        if (!thought.inProgress) {
            Text(
                stringResource(CoreR.string.common_copy),
                Modifier
                    .align(Alignment.End)
                    .rowClickable(role = Role.Button) { send(TranscriptAction.CopyTextTapped(body)) }
                    .heightIn(min = TranscriptMetrics.minimumHitSide)
                    .wrapContentHeight()
                    .padding(horizontal = TranscriptMetrics.compact),
                style = OpenCodeTextStyles.subheadline,
                color = colors.secondaryText,
            )
        }
    }
}

/** An open thought scrolls in its own frame past this, so a long one never pushes the answer off the screen. */
private val THOUGHT_MAX_HEIGHT = 320.dp

@Composable
private fun InlineRowDisclosure(
    entry: TranscriptEntry,
    row: InlineToolRow,
    bodies: List<Pair<String, OpenCodeToolCall>>,
    thought: InlineToolRow.Kind.Thought? = null,
    isAlone: Boolean = false,
) {
    val disclosure = LocalTranscriptRowContext.current.disclosure
    val startsOpen = row.startsOpen(disclosure.verbosity, disclosure.thinking)
    val expanded = disclosure.isOpen(Kind, row.id, startsOpen)
    val toggle = { disclosure.toggle(Kind, row.id, entry.id, crossFades = true, startsOpen = startsOpen) }
    val failedLabel = stringResource(R.string.transcript_tool_failed)
    val runningLabel = stringResource(R.string.transcript_tool_running)
    val expandedLabel = stringResource(R.string.transcript_expanded)
    val collapsedLabel = stringResource(R.string.transcript_collapsed)
    var detailFits by remember(row.id) { mutableStateOf(true) }
    val labelHeight: FiniteAnimationSpec<IntSize> = if (rememberReduceMotion()) snap() else DisclosureMotion.spring(opening = true).spec(IntSize.VisibilityThreshold)
    Column {
        // A lone thought's group header is its label; its own label arrives when a tool joins it.
        AnimatedVisibility(
            visible = !isAlone,
            enter = DisclosedTransition.enter + expandVertically(labelHeight, expandFrom = Alignment.Top),
            exit = ExitTransition.None,
        ) {
            InlineRowLabel(
                row,
                Modifier
                    .rowHitTarget(
                        top = 0.dp,
                        bottom = 0.dp,
                        target = Modifier.rowClickable(
                            role = Role.Button,
                            onClickLabel = if (expanded) stringResource(R.string.transcript_tool_hide_click_label) else stringResource(R.string.transcript_tool_show_click_label),
                            onClick = toggle,
                        ),
                    )
                    .semantics(mergeDescendants = true) {
                        stateDescription = listOfNotNull(
                            if (row.isFailed) failedLabel else if (row.isRunning) runningLabel else null,
                            if (expanded) expandedLabel else collapsedLabel,
                        ).joinToString(", ")
                    },
                onDetailFits = { detailFits = it },
            )
        }
        DisclosedContent(expanded) {
            if (thought != null) {
                val shape = RoundedCornerShape(TranscriptMetrics.controlCornerRadius)
                ThoughtBody(
                    row.id,
                    thought,
                    // Alone, the band around it is its frame.
                    if (isAlone) Modifier.padding(vertical = TranscriptMetrics.compact) else Modifier
                        .padding(top = TranscriptMetrics.compact, end = TranscriptMetrics.compact, bottom = TranscriptMetrics.clustered)
                        .clip(shape)
                        .background(OpenCodeTheme.colors.canvas)
                        .border(0.5.dp, OpenCodeTheme.colors.border, shape)
                        .padding(TranscriptMetrics.standard),
                )
            } else {
                Column(Modifier.padding(top = TranscriptMetrics.compact), verticalArrangement = Arrangement.spacedBy(TranscriptMetrics.clustered)) {
                    val headerDetail = if (bodies.size == 1 && detailFits) row.detail else null
                    for ((id, call) in bodies) ToolBody(entry, id, call, headerDetail)
                }
            }
        }
    }
}

/**
 * The desktop's tool row (`basic-tool.css`): a faint tool glyph, a medium-weight name and a muted
 * detail; only commands are mono, and only failures are marked, in red.
 */
@Composable
private fun InlineRowLabel(row: InlineToolRow, modifier: Modifier = Modifier, onDetailFits: (Boolean) -> Unit = {}) {
    val colors = OpenCodeTheme.colors
    val style = OpenCodeTextStyles.subheadline
    Row(
        modifier.fillMaxWidth().padding(vertical = InlineRowMetrics.rowPadding),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(Modifier.height(with(LocalDensity.current) { style.lineHeight.toDp() }), contentAlignment = Alignment.Center) {
            OpenCodeIcon(
                toolGlyph(row),
                contentDescription = null,
                size = 16.dp,
                tint = if (row.isFailed) colors.danger else colors.tertiaryText,
            )
        }
        Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            InlineRowText(row, style, onDetailFits)
        }
    }
}

/** The tool's glyph, by name (the desktop shows one per tool kind). */
private fun toolGlyph(row: InlineToolRow): String {
    if (row.detailIsCommand) return "terminal"
    if (row.kind is InlineToolRow.Kind.Reads) return "doc.text"
    if (row.kind is InlineToolRow.Kind.Thought) return "text.bubble"
    val name = row.name.lowercase()
    return when {
        // Before "write": todowrite.
        "todo" in name -> "checklist"
        "read" in name -> "doc.text"
        "write" in name -> "doc"
        "edit" in name || "patch" in name -> "pencil"
        "grep" in name || "glob" in name || "search" in name || "find" in name || "list" in name -> "magnifyingglass"
        "fetch" in name || "web" in name -> "globe"
        else -> "hammer.fill"
    }
}

@Composable
private fun RowScope.InlineRowText(row: InlineToolRow, style: TextStyle, onDetailFits: (Boolean) -> Unit) {
    val colors = OpenCodeTheme.colors
    run {
        Text(
            row.name,
            Modifier.alignByBaseline().inlineRowPulse(row.isRunning),
            style = style.copy(fontWeight = FontWeight.Medium),
            color = if (row.isFailed) colors.danger else colors.text,
        )
        val detail = row.detail
        if (detail != null) {
            val unlimited = isAccessibilityTextSize()
            Text(
                detail,
                Modifier.alignByBaseline().weight(1f, fill = false),
                style = if (row.detailIsCommand) TranscriptFonts.toolFont else style,
                color = if (row.isFailed) colors.danger else colors.secondaryText,
                maxLines = if (unlimited) Int.MAX_VALUE else 1,
                overflow = TextOverflow.Ellipsis,
                onTextLayout = { onDetailFits(!it.hasVisualOverflow) },
            )
        }
        row.repeatCount?.let { Text("×$it", Modifier.alignByBaseline(), style = style, color = colors.tertiaryText) }
        // Denying is an answer, not a failure.
        if (row.isDenied) Text(stringResource(R.string.transcript_tool_denied), Modifier.alignByBaseline(), style = style, color = colors.secondaryText)
    }
}

/** iOS `foldedOutputLines`: long output folds after a screenful. */
private const val foldedOutputLines = 16

@Composable
private fun Folded(entry: TranscriptEntry, key: String, lineCount: Int, toggleModifier: Modifier = Modifier, content: @Composable (limit: Int) -> Unit) {
    val disclosure = LocalTranscriptRowContext.current.disclosure
    val showsAll = disclosure.isOpen(Kind, key)
    content(if (showsAll) Int.MAX_VALUE else foldedOutputLines)
    if (lineCount > foldedOutputLines) {
        Box(
            toggleModifier
                .heightIn(min = TranscriptMetrics.minimumHitSide)
                .rowHitTarget(top = 0.dp, bottom = 0.dp, target = Modifier.rowClickable { disclosure.toggle(Kind, key, entry.id) }),
            contentAlignment = Alignment.CenterStart,
        ) {
            Text(
                if (showsAll) stringResource(R.string.transcript_show_less) else pluralStringResource(R.plurals.transcript_tool_output_show_all, lineCount, lineCount),
                style = OpenCodeTextStyles.footnote.copy(fontWeight = FontWeight.Medium),
                color = OpenCodeTheme.colors.secondaryText,
            )
        }
    }
}

@Composable
private fun FoldedCode(entry: TranscriptEntry, key: String, text: String, color: Color) {
    val lineCount = remember(text) { text.split("\n").size }
    Folded(entry, key, lineCount) { limit ->
        SelectionContainer { WrappedCode(text, color, maxLines = limit) }
    }
}

/**
 * The desktop app's console block (iOS `toolBody`): what ran (command or readable arguments)
 * above a hairline, then the wrapped result. An edit shows its diff and a write the file's new
 * text instead. Anything long folds after a screenful. Never raw JSON: scalars read as text,
 * structures as compact JSON per argument.
 */
@Composable
internal fun ToolBody(entry: TranscriptEntry, id: String, call: OpenCodeToolCall, headerDetail: String? = null) {
    val context = LocalTranscriptRowContext.current
    val colors = OpenCodeTheme.colors
    val shellCommand = if (call.isShell) call.input.obj?.get("command")?.string?.nonEmpty else null
    val diffs = call.fileChanges.filter { it.patch != null }
    val written = if (call.name == "write") call.input.obj?.get("content")?.string?.nonEmpty else null
    val oldText = call.input.obj?.get("oldString")?.string
    val newText = call.input.obj?.get("newString")?.string
    val replaced = if (diffs.isEmpty() && oldText != null && newText != null) remember(oldText, newText) { DiffPreviewLines.replacement(oldText, newText) } else emptyList()
    val showsChange = diffs.isNotEmpty() || replaced.isNotEmpty() || written != null
    val output = if (showsChange) "" else call.output.joinToString("\n").trim('\n', '\r')
    val showsError = call.error != null && (call.decline == null || call.declineReason != null)
    val hasResult = output.isNotEmpty() || showsError
    val command = if (shellCommand == headerDetail && hasResult) null else shellCommand
    val arguments = if (showsChange) emptyList() else call.arguments.filter { (_, value) -> value != headerDetail }
    val shape = RoundedCornerShape(TranscriptMetrics.controlCornerRadius)
    val hasInput = command != null || arguments.isNotEmpty() || showsChange
    Column(
        Modifier
            .padding(end = TranscriptMetrics.compact, bottom = TranscriptMetrics.clustered)
            .fillMaxWidth()
            .clip(shape)
            // The page's own fill, so the box stands off the opened group's faint band around it
            // (on the band's fill it nearly vanished in light).
            .background(colors.canvas)
            .border(0.5.dp, colors.border, shape),
    ) {
        for (file in diffs) {
            val patch = file.patch ?: continue
            val lines = remember(patch) { DiffPreviewLines.lines(patch, limit = Int.MAX_VALUE) }
            if (diffs.size > 1) {
                Text(file.path, Modifier.padding(start = TranscriptMetrics.standard, top = TranscriptMetrics.standard, end = TranscriptMetrics.standard), style = TranscriptFonts.toolFont, color = colors.secondaryText)
            }
            Folded(entry, "$id-diff-${file.path}", lines.size, Modifier.padding(horizontal = TranscriptMetrics.standard)) { limit ->
                DiffPreview(lines.take(limit), Modifier.padding(vertical = TranscriptMetrics.clustered), wraps = true)
            }
        }
        if (replaced.isNotEmpty()) {
            Folded(entry, "$id-diff", replaced.size, Modifier.padding(horizontal = TranscriptMetrics.standard)) { limit ->
                DiffPreview(replaced.take(limit), Modifier.padding(vertical = TranscriptMetrics.clustered), wraps = true)
            }
        }
        if (written != null) {
            Column(Modifier.fillMaxWidth().padding(TranscriptMetrics.standard)) { FoldedCode(entry, "$id-content", written, colors.text) }
        }
        if (command != null || arguments.isNotEmpty()) {
            SelectionContainer {
                Column(Modifier.fillMaxWidth().padding(TranscriptMetrics.standard), verticalArrangement = Arrangement.spacedBy(TranscriptMetrics.compact)) {
                    if (command != null) WrappedCode(command, colors.text)
                    for ((key, value) in arguments) {
                        Text(
                            buildAnnotatedString {
                                withStyle(SpanStyle(color = colors.secondaryText)) { append("$key  ") }
                                withStyle(SpanStyle(color = colors.text)) { append(value) }
                            },
                            style = TranscriptFonts.toolFont,
                        )
                    }
                }
            }
        }
        if (hasResult) {
            if (hasInput) HorizontalDivider(thickness = 0.5.dp, color = colors.border)
            Column(
                Modifier
                    .fillMaxWidth()
                    .background(colors.userBubble.copy(alpha = colors.userBubble.alpha * 0.6f))
                    .padding(TranscriptMetrics.standard),
                verticalArrangement = Arrangement.spacedBy(TranscriptMetrics.clustered),
            ) {
                if (output.isNotEmpty()) FoldedCode(entry, "$id-output", output, colors.secondaryText)
                if (call.decline != null) {
                    call.declineReason?.let { reason ->
                        SelectionContainer { Text(reason, style = TranscriptFonts.toolFont, color = colors.secondaryText) }
                    }
                } else {
                    call.error?.let { error ->
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            OpenCodeIcon("exclamationmark.circle.fill", contentDescription = null, Modifier.padding(top = 1.dp), size = 14.dp, tint = colors.danger)
                            SelectionContainer { Text(error, style = TranscriptFonts.toolFont, color = colors.danger) }
                        }
                    }
                }
            }
        }
        val file = call.fileReference
        if (file != null && !call.isRunningOrStreaming()) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.border)
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = TranscriptMetrics.minimumHitSide)
                    .transcriptDragSource(
                        TranscriptDragPayload.AgentFile(file, context.server, context.directory),
                        cornerRadius = TranscriptMetrics.controlCornerRadius,
                    )
                    .clickable(role = Role.Button) { context.send(TranscriptAction.OpenFile(file)) }
                    .padding(horizontal = TranscriptMetrics.standard),
                horizontalArrangement = Arrangement.spacedBy(TranscriptMetrics.clustered),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val name = file.name
                val style = OpenCodeTextStyles.footnote.copy(fontWeight = FontWeight.Medium)
                OpenCodeIcon(file.symbolName, contentDescription = null, size = OpenCodeIconSize.small, tint = colors.secondaryText)
                Text(stringResource(R.string.transcript_open_named, name), Modifier.weight(1f), style = style, color = colors.text, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                OpenCodeIcon("chevron.right", contentDescription = null, size = 14.dp, tint = colors.tertiaryText)
            }
        }
    }
}

@Composable
private fun WrappedCode(text: String, color: Color, maxLines: Int = Int.MAX_VALUE) {
    Text(text, Modifier.fillMaxWidth(), style = TranscriptFonts.toolFont, color = color, maxLines = maxLines, overflow = TextOverflow.Clip)
}

// Answered questions

/**
 * iOS `inlineQuestionView`: “Reply to Maya · Send it”, opening to the draft or question as a muted
 * quote and the options as offered, yours primary with a ✓. The answer leaves the header as it
 * opens, so it shows once.
 */
@Composable
private fun InlineQuestionView(entry: TranscriptEntry, id: String, call: OpenCodeToolCall, questions: List<OpenCodeQuestion>) {
    val disclosure = LocalTranscriptRowContext.current.disclosure
    val colors = OpenCodeTheme.colors
    val expanded = disclosure.isOpen(Kind, id)
    val summary = QuestionRowSummary(questions, call)
    val (lead, value) = summary.parts
    val lines = InlineQuestion.lines(questions, InlineQuestion.options(call), call.questionAnswers, summary.decline != null, summary.reason)
    val toggle = { disclosure.toggle(Kind, id, entry.id, crossFades = true) }
    val style = TranscriptFonts.metaFont()
    val expandedLabel = stringResource(R.string.transcript_expanded)
    val collapsedLabel = stringResource(R.string.transcript_collapsed)
    val hideQuestionLabel = stringResource(R.string.transcript_question_hide_click_label)
    val showQuestionLabel = stringResource(R.string.transcript_question_show_click_label)
    Column {
        val target = Modifier
            .rowClickable(onClick = toggle)
            .clearAndSetSemantics {
                contentDescription = summary.spoken
                stateDescription = if (expanded) expandedLabel else collapsedLabel
                role = Role.Button
                onClick(if (expanded) hideQuestionLabel else showQuestionLabel) { toggle(); true }
            }
        val headerModifier = Modifier.fillMaxWidth().rowHitTarget(target = target)
        if (isAccessibilityTextSize()) {
            Text(
                buildAnnotatedString {
                    withStyle(SpanStyle(color = colors.secondaryText)) { append(lead) }
                    if (!expanded && value != null) withStyle(SpanStyle(color = colors.text)) { append(" · $value") }
                },
                headerModifier,
                style = style,
            )
        } else {
            // Top-aligned (one style, so the baselines agree): baseline alignment while
            // AnimatedVisibility adds or drops its text crashes compose-ui 1.12.1 (b/549552303;
            // see InlineToolGroupHeaderLabel).
            Row(headerModifier) {
                Text(lead, style = style, color = colors.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (value != null) {
                    AnimatedVisibility(!expanded, Modifier.weight(1f, fill = false), enter = DisclosedTransition.enter, exit = DisclosedTransition.exit) {
                        Text(" · $value", style = style, color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
        DisclosedBand(expanded) {
            Column {
                for (line in lines) InlineQuestionLine(line)
            }
        }
    }
}

@Composable
private fun InlineQuestionLine(line: InlineQuestion.Line) {
    val colors = OpenCodeTheme.colors
    val color = when (line.kind) {
        InlineQuestion.Line.Kind.Chosen, InlineQuestion.Line.Kind.Decision -> colors.text
        InlineQuestion.Line.Kind.Header, InlineQuestion.Line.Kind.Prompt, InlineQuestion.Line.Kind.Note -> colors.secondaryText
        InlineQuestion.Line.Kind.Unchosen -> colors.tertiaryText
    }
    Row(
        Modifier.fillMaxWidth().padding(vertical = InlineRowMetrics.rowPadding).semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        SelectionContainer(Modifier.alignByBaseline().weight(1f, fill = false)) {
            Text(
                line.text,
                style = if (line.kind == InlineQuestion.Line.Kind.Header) {
                    OpenCodeTextStyles.caption1.copy(fontWeight = FontWeight.SemiBold)
                } else {
                    OpenCodeTextStyles.subheadline
                },
                color = color,
            )
        }
        if (line.kind == InlineQuestion.Line.Kind.Chosen) {
            OpenCodeIcon("checkmark", contentDescription = stringResource(R.string.transcript_question_chosen_description), Modifier.align(Alignment.CenterVertically).size(12.dp), size = 12.dp, tint = colors.secondaryText)
        }
    }
}

// Bands

/**
 * An opened Used N group's or answered question's band: helper B's [TranscriptBand] on the
 * row's own disclosure spring ([BandClock]), drawn below the row while it closes.
 */
@Composable
private fun DisclosedBand(isOpen: Boolean, content: @Composable () -> Unit) {
    BandClock(isOpen, Modifier.fillMaxWidth()) {
        TranscriptBand(verticalPadding = InlineRowMetrics.bandPadding) { Column { content() } }
    }
}
