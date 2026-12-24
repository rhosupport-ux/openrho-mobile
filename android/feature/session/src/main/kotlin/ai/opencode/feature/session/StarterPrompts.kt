package ai.opencode.feature.session

import ai.opencode.core.strings.localized
import androidx.compose.ui.draw.blur
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.runtime.remember
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.Animatable
import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.motion.HouseMotion
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.rhobear.design.orb.RhoOrbAtWork
import ai.rhobear.design.orb.RhoOrbWork
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import ai.opencode.core.ui.OpenCodeShape
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

object StarterPromptTunables {
    /** Header to prompts. */
    const val headerGap = 20f
}

/**
 * The first computer's ready session: one safe first job that shows the agent reading and answering,
 * then what was ticked under "Give it hands".
 */
fun SessionFeature.State.Companion.firstSessionStarters(hands: List<String> = emptyList()): List<String> =
    listOf(localized(R.string.session_starter_downloads)) + hands.take(3).map { localized(R.string.session_starter_set_up, it) }

/** With [text] typed in, not sent. */
fun SessionFeature.State.asking(text: String): SessionFeature.State =
    setTyped(text).copy(composerFocusRequest = composerFocusRequest + 1)

/**
 * Once there's something to send, the starter prompts retire for good: erasing it doesn't bring
 * them back.
 */
val SessionFeature.State.composingRetiresStarterPrompts: Boolean
    get() = starterPrompts.isNotEmpty() && hasPromptContent

/**
 * The start's own moment: the question, and the first jobs as cards, in the place of a draft's recent
 * projects. A tap types the prompt into the composer for the person to send; composing, they fade away.
 */
@Composable
fun StarterPromptList(prompts: List<String>, onPick: (String) -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    Column(modifier.fillMaxWidth().testTag("starter-prompts"), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(
            stringResource(R.string.session_starter_prompts_title),
            style = OpenCodeTextStyles.pageTitle.copy(lineBreak = LineBreak.Heading),
            color = colors.strongText,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(bottom = StarterPromptTunables.headerGap.dp).starterTextReveal(0).semantics { heading() },
        )
        Column(Modifier.widthIn(max = 480.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((index, prompt) in prompts.withIndex()) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(20.dp))
                        .background(MaterialTheme.colorScheme.surfaceContainerHigh)
                        .clickable(role = Role.Button, onClickLabel = stringResource(R.string.session_starter_prompt_pick_label)) { onPick(prompt) }
                        .heightIn(min = if (index == 0) 72.dp else 52.dp)
                        .padding(horizontal = 16.dp, vertical = 12.dp)
                        .testTag("starter-prompt"),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(
                        prompt, modifier = Modifier.weight(1f).starterTextReveal(index + 1), color = colors.text, maxLines = 4, overflow = TextOverflow.Ellipsis,
                        style = OpenCodeTextStyles.headline.copy(fontWeight = if (index == 0) FontWeight.SemiBold else FontWeight.Medium),
                    )
                    OpenCodeIcon(SFSymbol.ChevronRight, contentDescription = null, size = 14.dp, tint = colors.secondaryText)
                }
            }
        }
    }
}

/** Instead of the first session, until the computer has something to think with. It leaves by itself once it does. */
@Composable
internal fun OneThingLeft(isAsking: Boolean, onStart: () -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    Column(
        modifier.background(colors.canvas).pointerInput(Unit) {}.windowInsetsPadding(WindowInsets.bottomSafeArea).padding(horizontal = 20.dp).testTag("one-thing-left"),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(stringResource(R.string.session_no_models_title), style = OpenCodeTextStyles.pageTitle.copy(lineBreak = LineBreak.Heading), color = colors.strongText, textAlign = TextAlign.Center, modifier = Modifier.semantics { heading() })
            Text(stringResource(R.string.session_no_models_note), style = OpenCodeTextStyles.pageLead.copy(lineBreak = LineBreak.Heading), color = colors.secondaryText, textAlign = TextAlign.Center, modifier = Modifier.widthIn(max = 320.dp))
        }
        Box(
            Modifier.widthIn(max = 480.dp).fillMaxWidth().padding(vertical = 20.dp).heightIn(min = 50.dp).clip(OpenCodeShape.capsule).background(colors.accent)
                .clickable(enabled = !isAsking, role = Role.Button, onClick = onStart).padding(horizontal = 16.dp, vertical = 12.dp),
            contentAlignment = Alignment.Center,
        ) { Text(stringResource(R.string.session_no_models_done), style = OpenCodeTextStyles.headline.copy(fontSize = 17.sp, fontWeight = FontWeight.SemiBold), color = colors.canvas.copy(alpha = if (isAsking) 0.6f else 1f)) }
    }
}

/** Decorative entrance only: the prompt and its tap target already exist. */
@Composable
private fun Modifier.starterTextReveal(line: Int): Modifier {
    val reduced = rememberReduceMotion()
    val progress = remember { Animatable(0f) }
    LaunchedEffect(reduced) {
        progress.animateTo(1f, tween(
            durationMillis = if (reduced) HouseMotion.reducedDuration else HouseMotion.durationBase,
            delayMillis = if (reduced) 0 else line * HouseMotion.staggerLine,
            easing = HouseMotion.easeOut,
        ))
    }
    val reveal = graphicsLayer {
        alpha = progress.value
        translationY = if (reduced) 0f else HouseMotion.distanceRise.dp.toPx() * (1f - progress.value)
    }
    return if (reduced) reveal else reveal.blur((HouseMotion.blurL * (1f - progress.value)).dp)
}

/** The house orb over a new chat's projects, waiting for the first words; a short window has no room for it. */
@Composable
internal fun EmptyChatOrb() {
    if (LocalConfiguration.current.screenHeightDp < 600) return
    RhoOrbAtWork(
        RhoOrbWork.Waiting,
        ink = OpenCodeTheme.colors.text,
        ball = OpenCodeTheme.colors.accent,
        size = 72.dp,
        still = rememberReduceMotion(),
        modifier = Modifier.padding(bottom = 24.dp).clearAndSetSemantics {},
    )
}
