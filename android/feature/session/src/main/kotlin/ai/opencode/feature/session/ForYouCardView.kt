package ai.opencode.feature.session

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.inContainer
import ai.opencode.feature.media.LocalMediaPresenter
import ai.opencode.feature.media.MermaidTheme
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionFeature.State
import ai.opencode.feature.session.state.AgentState
import ai.opencode.feature.session.state.AgentStateLabel
import ai.opencode.feature.transcript.LocalTranscriptRowContext
import ai.opencode.feature.transcript.TranscriptAction
import ai.opencode.feature.transcript.TranscriptDisclosureState
import ai.opencode.feature.media.TranscriptMetrics
import ai.opencode.feature.media.AgentImageVisibility
import ai.opencode.feature.media.LocalAgentImageRow
import ai.opencode.feature.media.LocalAgentImageViewport
import ai.opencode.feature.transcript.TranscriptRowContext
import ai.opencode.feature.transcript.markdown.OpenCodeMarkdownBlock
import ai.opencode.feature.transcript.markdown.ui.LocalMarkdownImageMaxHeight
import ai.opencode.feature.transcript.markdown.ui.MarkdownBlocksView
import ai.opencode.server.model.ForYouCard
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsIgnoringVisibility
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** The card in place of the transcript. A request the session waits on comes first: it's answered in the chat. */
val State.shownForYou: ForYouCard? get() = forYou?.takeUnless { hasPendingRequests }

/**
 * What an agent chose to show, in place of its session's transcript: the words, then pictures, films
 * and recordings as the transcript shows them, then its own answers. The person's words go through
 * the composer below, microphone and all; either answer is an ordinary message to the session.
 */
@Composable
internal fun ForYouCardView(store: StoreOf<State, Action>, card: ForYouCard, top: Dp, scrollEdgeBridge: SessionScrollEdgeBridge) {
    val colors = OpenCodeTheme.colors
    val context = LocalContext.current
    val host = LocalSessionComposerHost.current
    val presenter = LocalMediaPresenter.current
    val server by store.observe { it.server }
    val directory by store.observe { it.session?.directory }
    val answered by store.observe { it.answeredForYouID == card.id }
    // The session's state, drawn as everywhere else. A card that asks waits for its person whatever the run says.
    val state by store.observe {
        AgentState.of(waitsForYou = card.asks, isRunning = it.isRunning, reported = it.session?.reported, pushed = null, speaks = false)
    }
    val theme = if (colors.isDark) MermaidTheme.Dark else MermaidTheme.Light
    val send: (TranscriptAction) -> Unit = remember(store, context, host, presenter, theme) {
        { SessionTranscriptView.handle(it, store, context, host, presenter, theme = theme) }
    }
    val row = remember(server, directory, card.sessionID, send) {
        TranscriptRowContext(server = server, sessionID = card.sessionID, directory = directory, disclosure = TranscriptDisclosureState(), send = send)
    }
    val blocks = remember(card) { OpenCodeMarkdownBlock.blocks(card.markdown) }
    // The card is this session's first content, as the transcript's first rows would be.
    LaunchedEffect(store, card.id) { store.send(Action.FirstContentFrameRendered) }
    val safeTop = WindowInsets.statusBarsIgnoringVisibility.inContainer().asPaddingValues().calculateTopPadding()
    val bottom = WindowInsets.ime.union(WindowInsets.bottomSafeArea).inContainer().asPaddingValues().calculateBottomPadding()
    val scroll = rememberScrollState()
    // The card's pictures are read as they come on screen, as the transcript's are.
    val viewport = remember { SessionMediaImageViewport() }
    val visibility = remember { dependency(AgentImageVisibility) }
    DisposableEffect(viewport) {
        visibility.register(viewport)
        onDispose { visibility.unregister(viewport) }
    }
    LaunchedEffect(scroll) { snapshotFlow { scroll.value }.collect { visibility.setNeedsUpdate() } }
    // The answers stand over the composer, always in sight, however tall the picture is. While the
    // person types their own words the keyboard has their place.
    val typing = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    var choicesHeight by remember(card.id) { mutableIntStateOf(0) }
    val choicesSpace = with(LocalDensity.current) { choicesHeight.toDp() }
    val composerTop = bottom + scrollEdgeBridge.composerHeight.dp
    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier
                .fillMaxSize()
                .onGloballyPositioned {
                    viewport.bounds = it.boundsInWindow()
                    visibility.setNeedsUpdate()
                }
                .verticalScroll(scroll)
                .padding(top = safeTop + top, bottom = composerTop + choicesSpace + 16.dp)
                .wrapContentWidth()
                .widthIn(max = TranscriptMetrics.readableColumnWidth)
                .fillMaxWidth()
                .padding(horizontal = 20.dp)
                .testTag("for-you-card"),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            state?.let { AgentStateLabel(it) }
            Text(
                card.title,
                style = OpenCodeTextStyles.title2.copy(fontWeight = FontWeight.Bold),
                color = colors.strongText,
                modifier = Modifier.semantics { heading() },
            )
            CompositionLocalProvider(LocalTranscriptRowContext provides row, LocalAgentImageViewport provides viewport, LocalAgentImageRow provides card.id, LocalMarkdownImageMaxHeight provides if (card.choices.isEmpty()) 360.dp else 220.dp) {
                MarkdownBlocksView(blocks, Modifier.fillMaxWidth(), rowID = "for-you-${card.id}", revealItem = null)
            }
        }
        if (card.choices.isNotEmpty() && !typing) {
            ForYouChoices(
                card, answered,
                onPick = { store.send(Action.ForYouChoiceTapped(it)) },
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = composerTop)
                    .widthIn(max = TranscriptMetrics.readableColumnWidth)
                    .fillMaxWidth()
                    .onSizeChanged { choicesHeight = it.height }
                    .background(colors.canvas)
                    .padding(start = 12.dp, top = 12.dp, end = 12.dp, bottom = 16.dp),
            )
        }
    }
}

@Composable
private fun ForYouChoices(card: ForYouCard, answered: Boolean, onPick: (ForYouCard.Choice) -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    val accent = MaterialTheme.colorScheme.primary
    val shape = RoundedCornerShape(18.dp)
    var picked by remember(card.id) { mutableStateOf<ForYouCard.Choice?>(null) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((index, choice) in card.choices.withIndex()) {
            val leads = if (picked == null) index == 0 else picked == choice
            Column(
                Modifier
                    .fillMaxWidth()
                    .alpha(if (answered && picked != choice) 0.4f else 1f)
                    .clip(shape)
                    .border(if (leads) 2.dp else 1.dp, if (leads) accent else colors.border, shape)
                    .clickable(enabled = !answered, role = Role.Button) {
                        picked = choice
                        onPick(choice)
                    }
                    .heightIn(min = 52.dp)
                    .padding(horizontal = 16.dp, vertical = 8.dp)
                    .testTag("for-you-choice"),
                verticalArrangement = Arrangement.Center,
            ) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(choice.label, Modifier.weight(1f), style = OpenCodeTextStyles.headline.copy(fontWeight = FontWeight.SemiBold), color = colors.text)
                    if (index == 0 && !answered) {
                        Text(stringResource(R.string.session_for_you_recommended), style = OpenCodeTextStyles.footnote.copy(fontWeight = FontWeight.SemiBold), color = accent)
                    }
                }
                choice.detail?.let { Text(it, style = OpenCodeTextStyles.subheadline, color = colors.secondaryText) }
            }
        }
    }
}
