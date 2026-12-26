package ai.opencode.feature.transcript.rows

import ai.opencode.core.R as CoreR
import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.motion.HouseMotion
import ai.opencode.core.motion.Motion
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.media.TranscriptMetrics
import ai.opencode.feature.transcript.R
import ai.opencode.feature.transcript.ReplyListen
import ai.opencode.feature.transcript.ReplyListenState
import ai.opencode.feature.transcript.markdown.OpenCodeMarkdownBlock
import ai.opencode.feature.transcript.user.TranscriptDragPayload
import ai.opencode.feature.transcript.user.transcriptDragSource
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.Crossfade
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.tween
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.stateDescription
import ai.opencode.core.sharing.AnswerVote
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.transcript.LocalListenProgress
import java.text.NumberFormat
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.delay

/**
 * The reply's copy glyph in its slot (iOS `ReplyCopyGlyph`). The Working line draws the same one
 * in the same place, so its handoff to the reply's end lands exactly on the button that replaces
 * it.
 */
object ReplyCopyGlyph {
    /** iOS's 44 pt slot → Android's 48 dp target width. */
    val slot: Dp = TranscriptMetrics.minimumHitSide

    /**
     * The glyph, not its tap target, lines up with the reply's text: its centre is 9 pt in from
     * the text edge (iOS −13 for a 44 pt slot; −15 for 48 dp).
     */
    val leading: Dp = 9.dp - slot / 2

    /** How far the Copy row's targets reach below their glyphs: at least 44 pt tall in all. */
    val targetBottom: Dp get() = max(TranscriptMetrics.turnHalf.value, 26f).dp

    /** The glyph ([copied] shows a checkmark), sized by the copy glyph so the row never shrinks. */
    @Composable
    fun Glyph(modifier: Modifier = Modifier, copied: Boolean = false) {
        // `.subheadline`, capped at `.xxxLarge` (iOS `dynamicTypeSize(...xxxLarge)`).
        val scale = min(LocalDensity.current.fontScale, 1.35f)
        val size = (17f * scale).dp
        Box(modifier.width(slot), contentAlignment = Alignment.Center) {
            val reduced = rememberReduceMotion()
            val rise = with(LocalDensity.current) { HouseMotion.distanceRise.dp.roundToPx() }
            AnimatedContent(
                targetState = copied,
                transitionSpec = {
                    val enter = tween<Float>(if (reduced) HouseMotion.reducedDuration else HouseMotion.durationEnter, easing = HouseMotion.easeOut)
                    val exit = tween<Float>(HouseMotion.durationInstant, easing = HouseMotion.easeIn)
                    val incoming = fadeIn(enter)
                    val outgoing = fadeOut(exit)
                    if (reduced) (incoming togetherWith outgoing).using(null)
                    else (incoming + slideInVertically(tween(HouseMotion.durationEnter, easing = HouseMotion.easeOut)) { rise } togetherWith
                        outgoing + slideOutVertically(tween(HouseMotion.durationInstant, easing = HouseMotion.easeIn)) { rise }).using(null)
                },
                label = "ReplyCopyGlyph",
            ) { isCopied ->
                OpenCodeIcon(if (isCopied) "checkmark" else "square.on.square", contentDescription = null, size = size, tint = OpenCodeTheme.colors.secondaryText)
            }
        }
    }
}

/**
 * Under a finished reply: copy the whole reply as Markdown, or listen to it (iOS `ReplyActions`). The reply's texts are parsed and serialized at tap
 * time; `SessionFeature` plays `.tap` and writes the clipboard for `TranscriptAction.CopyTextTapped`,
 * and owns playback for `TranscriptAction.ListenTapped`, as on iOS for Copy.
 */
@Composable
fun ReplyActions(
    texts: List<String>,
    listen: ReplyListen = ReplyListen(),
    modifier: Modifier = Modifier,
    /** Null where nothing reads aloud: no Listen button. */
    onListen: (() -> Unit)? = null,
    onListenMove: (seconds: Int) -> Unit = {},
    onListenSpeed: () -> Unit = {},
    /** The thumb the person gave this reply. */
    vote: AnswerVote? = null,
    /** Null where nothing can take a thumb: no thumbs. */
    onVote: ((AnswerVote) -> Unit)? = null,
    /** Null where nothing can take a report: no Report button. */
    onReport: (() -> Unit)? = null,
    onCopy: (String) -> Unit,
) {
    var copied by remember { mutableStateOf(false) }
    var copyGeneration by remember { mutableIntStateOf(0) }
    LaunchedEffect(copyGeneration) {
        if (copyGeneration == 0) return@LaunchedEffect
        delay(HouseMotion.durationHold.toLong())
        copied = false
    }
    val copy = {
        onCopy(OpenCodeMarkdownBlock.markdown(texts.flatMap { OpenCodeMarkdownBlock.blocks(it) }))
        copied = true
        copyGeneration += 1
    }
    // Dragging the glyph carries the reply as Markdown (iOS `.markdownBlocks(blocks)`).
    val dragPayload = remember(texts) { TranscriptDragPayload.MarkdownBlocks(texts.flatMap { OpenCodeMarkdownBlock.blocks(it) }) }
    val label = if (copied) stringResource(CoreR.string.common_copied) else stringResource(R.string.transcript_reply_copy_description)
    val isReading = onListen != null && (listen.state == ReplyListenState.Playing || listen.state == ReplyListenState.Paused)
    Row(modifier) {
        // Its slot already starts 15 dp out from the text, 1 dp from the screen's edge; the target goes no further.
        ReplyCopyGlyph.Glyph(
            copied = copied,
            modifier = Modifier
                .then(if (isReading) Modifier.align(Alignment.CenterVertically) else Modifier)
                .offset(x = ReplyCopyGlyph.leading)
                .rowHitTarget(
                    top = TranscriptMetrics.flowHalf,
                    bottom = ReplyCopyGlyph.targetBottom,
                    leading = 0.dp,
                    target = Modifier
                        .transcriptDragSource(dragPayload, cornerRadius = 8.dp)
                        .rowClickable(onClick = copy)
                        .clearAndSetSemantics {
                            contentDescription = label
                            role = Role.Button
                            onClick { copy(); true }
                        },
                ),
        )
        if (isReading) ReplyPlayBarButton(R.string.transcript_listen_back, Modifier.align(Alignment.CenterVertically), { onListenMove(-JUMP_SECONDS) }) { JumpGlyph(isForward = false) }
        if (onListen != null) ReplyListenGlyph(listen.state, if (isReading) Modifier.align(Alignment.CenterVertically) else Modifier, onListen)
        if (isReading) {
            ReplyPlayBarButton(R.string.transcript_listen_forward, Modifier.align(Alignment.CenterVertically), { onListenMove(JUMP_SECONDS) }) { JumpGlyph(isForward = true) }
            val speed = "${NumberFormat.getNumberInstance().format(listen.speed)}×"
            ReplyPlayBarButton(R.string.transcript_listen_speed, Modifier.align(Alignment.CenterVertically), onListenSpeed, value = speed) {
                Text(speed, color = OpenCodeTheme.colors.secondaryText, style = OpenCodeTextStyles.footnote, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
            }
            if (listen.note == null && listen.sentence == null) ReplyListenProgress(Modifier.align(Alignment.CenterVertically).weight(1f))
        }
        // The bar takes the row while it reads.
        if (onVote != null && !isReading) {
            for (thumb in AnswerVote.entries) ReplyVoteGlyph(thumb, isGiven = vote == thumb) { onVote(thumb) }
        }
        if (onReport != null && !isReading) ReplyReportGlyph(onReport)
        val said = listen.sentence ?: listen.note?.let { stringResource(it) }
        said?.let { note ->
            Text(
                note,
                Modifier.align(Alignment.CenterVertically).weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
                color = OpenCodeTheme.colors.secondaryText,
                style = OpenCodeTextStyles.footnote,
            )
        }
    }
}

/** The reply's Listen button, one [ReplyCopyGlyph.slot] beside Copy. */
@Composable
private fun ReplyListenGlyph(state: ReplyListenState, modifier: Modifier, onListen: () -> Unit) {
    // Same dynamic-type cap as the copy glyph so the row never grows unevenly.
    val scale = min(LocalDensity.current.fontScale, 1.35f)
    val size = (17f * scale).dp
    val label = stringResource(
        when (state) {
            ReplyListenState.Idle -> R.string.transcript_reply_listen_description
            ReplyListenState.Loading -> R.string.transcript_reply_listen_stop
            ReplyListenState.Playing -> R.string.transcript_reply_listen_pause
            ReplyListenState.Paused -> R.string.transcript_reply_listen_resume
            ReplyListenState.Failed -> R.string.transcript_reply_listen_retry
        },
    )
    Box(
        modifier
            .width(ReplyCopyGlyph.slot)
            .rowHitTarget(
                top = TranscriptMetrics.flowHalf,
                bottom = ReplyCopyGlyph.targetBottom,
                leading = 0.dp,
                target = Modifier
                    .rowClickable(onClick = onListen)
                    .clearAndSetSemantics {
                        contentDescription = label
                        role = Role.Button
                        onClick { onListen(); true }
                    },
            ),
        contentAlignment = Alignment.Center,
    ) {
        Crossfade(state, animationSpec = Motion.swap.animation(reduceMotion = rememberReduceMotion()), label = "ReplyListenGlyph") { current ->
            when (current) {
                ReplyListenState.Loading -> CircularProgressIndicator(
                    modifier = Modifier.size(size),
                    color = OpenCodeTheme.colors.secondaryText,
                    strokeWidth = 2.dp,
                )
                else -> OpenCodeIcon(
                    when (current) {
                        ReplyListenState.Playing -> "pause.fill"
                        ReplyListenState.Paused -> "play.fill"
                        ReplyListenState.Failed -> "exclamationmark.circle"
                        else -> "speaker.wave.2"
                    },
                    contentDescription = null,
                    size = size,
                    tint = when (current) {
                        ReplyListenState.Failed -> OpenCodeTheme.colors.danger
                        else -> OpenCodeTheme.colors.secondaryText
                    },
                )
            }
        }
    }
}

private const val JUMP_SECONDS = 15

/** One button of the play bar, at least the row's own slot wide. [value] is what it stands at. */
@Composable
private fun ReplyPlayBarButton(@StringRes label: Int, modifier: Modifier, onClick: () -> Unit, value: String? = null, glyph: @Composable () -> Unit) {
    val description = stringResource(label)
    Box(
        modifier
            .widthIn(min = ReplyCopyGlyph.slot)
            .rowHitTarget(
                top = TranscriptMetrics.flowHalf,
                bottom = ReplyCopyGlyph.targetBottom,
                leading = 0.dp,
                target = Modifier
                    .rowClickable(onClick = onClick)
                    .clearAndSetSemantics {
                        contentDescription = description
                        if (value != null) stateDescription = value
                        role = Role.Button
                        onClick { onClick(); true }
                    },
            ),
        contentAlignment = Alignment.Center,
    ) { glyph() }
}

/** An arrow round the 15 it jumps; Material has none for 15. Media controls keep their sides in right-to-left text. */
@Composable
private fun JumpGlyph(isForward: Boolean) {
    val size = 22f * min(LocalDensity.current.fontScale, 1.35f)
    Box(contentAlignment = Alignment.Center) {
        OpenCodeIcon(
            SFSymbol.ArrowCounterclockwise,
            contentDescription = null,
            modifier = Modifier.graphicsLayer { scaleX = if (isForward) -1f else 1f },
            size = size.dp,
            tint = OpenCodeTheme.colors.secondaryText,
        )
        Text(
            NumberFormat.getIntegerInstance().format(JUMP_SECONDS),
            Modifier.offset(y = (size * 0.06f).dp),
            color = OpenCodeTheme.colors.secondaryText,
            fontSize = with(LocalDensity.current) { (size * 0.34f).dp.toSp() },
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            softWrap = false,
        )
    }
}

/** How far the reading is. */
@Composable
private fun ReplyListenProgress(modifier: Modifier) {
    val progress by LocalListenProgress.current.collectAsState()
    val colors = OpenCodeTheme.colors
    LinearProgressIndicator(
        progress = { progress },
        modifier = modifier.padding(horizontal = 8.dp).height(3.dp),
        color = colors.secondaryText,
        trackColor = colors.secondaryText.copy(alpha = 0.2f),
        gapSize = 0.dp,
        drawStopIndicator = {},
    )
}

/** One thumb under the reply (OpenRho), filled once it is given. */
@Composable
private fun ReplyVoteGlyph(thumb: AnswerVote, isGiven: Boolean, onTap: () -> Unit) {
    val scale = min(LocalDensity.current.fontScale, 1.35f)
    val isUp = thumb == AnswerVote.Up
    val label = stringResource(if (isUp) R.string.transcript_vote_up else R.string.transcript_vote_down)
    Box(
        Modifier
            .width(ReplyCopyGlyph.slot)
            .rowHitTarget(
                top = TranscriptMetrics.flowHalf,
                bottom = ReplyCopyGlyph.targetBottom,
                leading = 0.dp,
                target = Modifier
                    .rowClickable(onClick = onTap)
                    .clearAndSetSemantics {
                        contentDescription = label
                        role = Role.Button
                        selected = isGiven
                        onClick { onTap(); true }
                    },
            ),
        contentAlignment = Alignment.Center,
    ) {
        OpenCodeIcon(
            when {
                isUp -> if (isGiven) SFSymbol.HandThumbsupFill else SFSymbol.HandThumbsup
                else -> if (isGiven) SFSymbol.HandThumbsdownFill else SFSymbol.HandThumbsdown
            },
            contentDescription = null,
            size = (17f * scale).dp,
            tint = OpenCodeTheme.colors.secondaryText,
        )
    }
}

/** The reply's Report button (OpenRho), one [ReplyCopyGlyph.slot] after the others: opens the report sheet. */
@Composable
private fun ReplyReportGlyph(onReport: () -> Unit) {
    val scale = min(LocalDensity.current.fontScale, 1.35f)
    val label = stringResource(R.string.transcript_reply_report)
    Box(
        Modifier
            .width(ReplyCopyGlyph.slot)
            .rowHitTarget(
                top = TranscriptMetrics.flowHalf,
                bottom = ReplyCopyGlyph.targetBottom,
                leading = 0.dp,
                target = Modifier
                    .rowClickable(onClick = onReport)
                    .clearAndSetSemantics {
                        contentDescription = label
                        role = Role.Button
                        onClick { onReport(); true }
                    },
            ),
        contentAlignment = Alignment.Center,
    ) {
        OpenCodeIcon("exclamationmark.bubble", contentDescription = null, size = (17f * scale).dp, tint = OpenCodeTheme.colors.secondaryText)
    }
}

/** A centred time, the day a step heavier, like Messages (iOS `TranscriptTimeStamp`). */
@Composable
fun TranscriptTimeStamp(text: String, modifier: Modifier = Modifier) {
    val parts = text.split("\t", limit = 2)
    val style = OpenCodeTextStyles.caption1.copy(fontFeatureSettings = "tnum")
    val annotated = buildAnnotatedString {
        if (parts.size == 2) {
            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(parts[0]) }
            append(" ${parts[1]}")
        } else {
            append(text)
        }
    }
    Text(
        annotated,
        modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = TranscriptTimeStamps.accessibilityLabel(text) },
        style = style,
        color = OpenCodeTheme.colors.secondaryText,
        textAlign = TextAlign.Center,
    )
}
