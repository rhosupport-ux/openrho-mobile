package ai.opencode.feature.session

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.ui.OpenCodeTheme
import ai.rhobear.design.orb.RhoOrbAtWork
import ai.rhobear.design.orb.RhoOrbWork
import android.view.accessibility.AccessibilityManager
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay

/** Scopes the shells' cached glyph models, so a glyph keeps its motion across remounts. */
val LocalAgentActivityScope = compositionLocalOf<String?> { null }

/** 60 Hz looks better than 30; Apple would allow lower. */
internal const val GLYPH_FRAME_INTERVAL = 1.0 / 60.0

/**
 * Our dotted orb ([RhoOrbAtWork]) for work beside the main run: a subagent, a script, the background
 * capsule, the session sheet. What it does comes from the app's own signals, looked at twice a second.
 * Reduce Motion shows each state's still picture.
 *
 * @param source where its state comes from ([AgentActivitySource.Running] for work with no finer signal).
 * @param isPaused hidden behind something that stands in for it: it holds still.
 */
@Composable
fun AgentActivityGlyph(
    source: AgentActivitySource,
    modifier: Modifier = Modifier,
    size: Dp = 20.dp,
    isPaused: Boolean = false,
) {
    val lab = AgentActivityLab.override
    val currentSource by rememberUpdatedState(source)
    val currentLab by rememberUpdatedState(lab)
    var shown by remember { mutableStateOf(source.activity(AgentActivityClock.now(), lab)) }
    var tools by remember { mutableStateOf(source.counts(AgentActivityClock.now(), lab).tool) }
    LaunchedEffect(isPaused, source, lab) {
        while (true) {
            val now = AgentActivityClock.now()
            shown = currentSource.activity(now, currentLab)
            tools = currentSource.counts(now, currentLab).tool
            if (isPaused) return@LaunchedEffect
            delay(500)
        }
    }
    // An end that was already there when the row came shows as it stands, without its arrival.
    var worked by remember { mutableStateOf(!shown.isFinal) }
    if (!shown.isFinal && !worked) worked = true
    val label = shown.label
    val isFinal = shown.isFinal
    val runningDescription = stringResource(R.string.session_activity_running_description)
    Box(
        modifier.clearAndSetSemantics {
            contentDescription = if (isFinal) label else runningDescription
            stateDescription = if (isFinal) "" else label
        },
    ) {
        RhoOrbAtWork(
            shown.orb,
            ink = OpenCodeTheme.colors.text,
            ball = OpenCodeTheme.colors.accent,
            size = size,
            tools = tools,
            good = if (OpenCodeTheme.colors.isDark) Color(0xFF8DE4AB) else Color(0xFF13703B), // the house look's green
            bad = OpenCodeTheme.colors.danger,
            still = rememberReduceMotion() || rememberTouchExplorationEnabled() || isPaused || shown == AgentActivity.idle || (isFinal && !worked),
        )
    }
}

/** What our orb does for each activity. */
val AgentActivity.orb: RhoOrbWork
    get() = when (this) {
        AgentActivity.tool -> RhoOrbWork.Tool
        AgentActivity.streaming -> RhoOrbWork.Writing
        AgentActivity.waiting -> RhoOrbWork.Waiting
        AgentActivity.done -> RhoOrbWork.Done
        AgentActivity.failed -> RhoOrbWork.Failed
        AgentActivity.idle, AgentActivity.startup, AgentActivity.thinking, AgentActivity.longWork, AgentActivity.handoff -> RhoOrbWork.Thinking
    }

@Composable
internal fun rememberTouchExplorationEnabled(): Boolean {
    val context = LocalContext.current
    val manager = remember(context) { context.getSystemService(AccessibilityManager::class.java) }
    var enabled by remember(manager) { mutableStateOf(manager?.isTouchExplorationEnabled == true) }
    DisposableEffect(manager) {
        if (manager == null) return@DisposableEffect onDispose {}
        val listener = AccessibilityManager.TouchExplorationStateChangeListener { enabled = it }
        enabled = manager.isTouchExplorationEnabled
        manager.addTouchExplorationStateChangeListener(listener)
        onDispose { manager.removeTouchExplorationStateChangeListener(listener) }
    }
    return enabled
}
