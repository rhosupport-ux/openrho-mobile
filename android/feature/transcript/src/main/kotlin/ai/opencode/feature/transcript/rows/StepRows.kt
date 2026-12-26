package ai.opencode.feature.transcript.rows

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.StateSymbol
import ai.opencode.feature.media.TranscriptMetrics
import ai.opencode.feature.transcript.LocalTranscriptRowContext
import ai.opencode.feature.transcript.R
import ai.opencode.feature.transcript.TranscriptDisclosureState
import ai.opencode.feature.transcript.TranscriptEntry
import ai.opencode.feature.transcript.list.LocalTranscriptTimelinePaused
import ai.opencode.feature.transcript.markdown.ui.DisclosedContent
import ai.opencode.server.model.OpenCodeToolCall
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp

/** Rho's blue ball, beside the one step in work. */
private val ball = Brush.radialGradient(listOf(Color(0xFFF2FAFF), Color(0xFF6FC4FF), Color(0xFF0F4FE0)))

/** One step: tap and it grows open to the files it touched; tap a file for its change. */
@Composable
internal fun CalmStepView(entry: TranscriptEntry, line: StepLine) {
    val disclosure = LocalTranscriptRowContext.current.disclosure
    val kind = TranscriptDisclosureState.Kind.Tools
    val key = "step:${line.id}"
    val expanded = disclosure.isOpen(kind, key)
    val toggle = { disclosure.toggle(kind, key, entry.id, crossFades = true) }
    val colors = OpenCodeTheme.colors
    val running = line.isRunning
    val still = !running || rememberReduceMotion() || LocalTranscriptTimelinePaused.current
    val ink = if (running) colors.text else colors.secondaryText
    val expandedLabel = stringResource(R.string.transcript_expanded)
    val collapsedLabel = stringResource(R.string.transcript_collapsed)
    Column {
        Row(
            Modifier
                .fillMaxWidth()
                .heightIn(min = 36.dp)
                .rowHitTarget(
                    target = Modifier.rowClickable(onClick = toggle).clearAndSetSemantics {
                        contentDescription = line.spoken
                        stateDescription = if (expanded) expandedLabel else collapsedLabel
                        role = Role.Button
                        onClick { toggle(); true }
                    },
                ),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StateSymbol(line.step.sign, 18.dp, ink, Modifier.breathing(!still), still = still, file = "step-signs", draws = running)
            Text(
                buildAnnotatedString {
                    withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(line.verb) }
                    append(" ")
                    append(line.thing)
                },
                Modifier.weight(1f).runningLight(!still, colors.canvas),
                style = OpenCodeTextStyles.subheadline,
                color = ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (line.isFailed) Text(stringResource(R.string.transcript_tool_failed), style = TranscriptFonts.metaFont(), color = colors.danger)
            if (line.isDenied) Text(stringResource(R.string.transcript_tool_denied), style = TranscriptFonts.metaFont(), color = colors.secondaryText)
            if (!running) QuietCounts(line.changed)
            if (running) Box(Modifier.size(8.dp).background(ball, CircleShape))
        }
        DisclosedContent(expanded) {
            Column(Modifier.padding(start = 28.dp)) {
                for (call in line.calls) CalmFileRow(entry, call)
            }
        }
    }
}

@Composable
private fun CalmFileRow(entry: TranscriptEntry, call: OpenCodeToolCall) {
    val disclosure = LocalTranscriptRowContext.current.disclosure
    val kind = TranscriptDisclosureState.Kind.Tools
    val key = "file:${call.callID}"
    val expanded = disclosure.isOpen(kind, key)
    val toggle = { disclosure.toggle(kind, key, entry.id, crossFades = true) }
    val colors = OpenCodeTheme.colors
    val name = call.subtitle ?: call.displayName
    Column {
        Row(
            Modifier
                .fillMaxWidth()
                .heightIn(min = 34.dp)
                .rowHitTarget(target = Modifier.rowClickable(role = Role.Button, onClick = toggle)),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(name, Modifier.weight(1f), style = TranscriptFonts.toolFont, color = colors.text, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            QuietCounts(StepLine.changedLines(call))
            OpenCodeIcon(if (expanded) "chevron.down" else "chevron.right", contentDescription = null, size = 14.dp, tint = colors.tertiaryText)
        }
        DisclosedContent(expanded) {
            Box(Modifier.padding(top = TranscriptMetrics.compact)) { ToolBody(entry, call.callID, call, name) }
        }
    }
}

@Composable
private fun QuietCounts(changed: Pair<Int, Int>) {
    val (added, removed) = changed
    val text = listOfNotNull("+$added".takeIf { added > 0 }, "-$removed".takeIf { removed > 0 }).joinToString("  ")
    if (text.isNotEmpty()) {
        Text(text, style = TranscriptFonts.metaFont().copy(fontFeatureSettings = "tnum"), color = OpenCodeTheme.colors.tertiaryText)
    }
}

/** The working sign breathes. Read in the layer, so nothing is composed again. */
@Composable
private fun Modifier.breathing(active: Boolean): Modifier {
    if (!active) return this
    val breath by rememberInfiniteTransition(label = "StepBreath")
        .animateFloat(0f, 1f, infiniteRepeatable(tween(1200), RepeatMode.Reverse), label = "StepBreath")
    return graphicsLayer {
        alpha = 1f - 0.45f * breath
        scaleX = 1f - 0.12f * breath
        scaleY = scaleX
    }
}

/** A soft light runs through the words: they are dimmed toward the page except where it passes. */
@Composable
private fun Modifier.runningLight(active: Boolean, page: Color): Modifier {
    if (!active) return this
    val phase by rememberInfiniteTransition(label = "StepLight")
        .animateFloat(0f, 1f, infiniteRepeatable(tween(2600, easing = LinearEasing)), label = "StepLight")
    return graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
        drawContent()
        val half = size.width * 0.35f
        val middle = -half + (size.width + 2 * half) * phase
        val dim = page.copy(alpha = 0.5f)
        drawRect(Brush.horizontalGradient(listOf(dim, Color.Transparent, dim), startX = middle - half, endX = middle + half), blendMode = BlendMode.SrcAtop)
    }
}
