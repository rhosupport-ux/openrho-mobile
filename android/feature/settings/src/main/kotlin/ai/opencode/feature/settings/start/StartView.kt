package ai.opencode.feature.settings.start

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.TemplateAssetImage
import ai.opencode.feature.settings.places.PlaceSign
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.start.StartFeature.Action
import ai.opencode.feature.settings.start.StartFeature.Page
import ai.opencode.feature.settings.start.StartFeature.Request
import ai.rhobear.design.orb.RhoOrbAtWork
import ai.rhobear.design.orb.RhoOrbWork
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** The first start after its opening: the scenes, how to begin, and the computer. [signIn] is the app's own sign-in. */
@Composable
fun StartView(
    state: StartFeature.State,
    catalog: StartCatalog?,
    send: (Action) -> Unit,
    modifier: Modifier = Modifier,
    signIn: @Composable () -> Unit = {},
    /** Signed in: the account's computers, as they appear. */
    computers: (@Composable () -> Unit)? = null,
) {
    val reduceMotion = rememberReduceMotion()
    BackHandler { send(Action.Back) }
    Box(modifier.fillMaxSize().background(OpenCodeTheme.colors.canvas).safeDrawingPadding(), contentAlignment = Alignment.TopCenter) {
        AnimatedContent(
            targetState = state,
            contentKey = { it.page },
            transitionSpec = {
                val forward = if (targetState.page.ordinal >= initialState.page.ordinal) 1 else -1
                if (reduceMotion) fadeIn(tween(120)) togetherWith fadeOut(tween(80))
                else (fadeIn(tween(300)) + slideInHorizontally(tween(300)) { forward * it / 14 }) togetherWith fadeOut(tween(80))
            },
            modifier = Modifier.widthIn(max = 480.dp).fillMaxSize(),
            label = "start.page",
        ) { shown ->
            when (shown.page) {
                Page.Open -> Unit
                Page.Show -> StartFrame(
                    send, step = 1,
                    footer = { StartPrimary(stringResource(R.string.settings_start_next), { send(Action.Next) }) },
                ) {
                    StartTitle(stringResource(R.string.settings_start_job_title), Modifier.semantics { heading() })
                    StartLead(stringResource(R.string.settings_start_job_intro))
                    if (catalog != null) StartJobs(shown, catalog, send)
                    firstJob(shown.said().job)?.let { StartNote(stringResource(R.string.settings_start_first_job, it)) }
                }
                Page.Choose -> StartFrame(send, step = 2, centred = true, footer = {}) {
                    StartTitle(stringResource(R.string.settings_start_how_title), Modifier.semantics { heading() })
                    StartLead(stringResource(R.string.settings_start_how_later))
                    StartHow(send)
                }
                Page.May -> StartFrame(
                    send, step = 3, centred = true,
                    footer = { StartPrimary(stringResource(R.string.settings_start_next), { send(Action.Next) }) },
                ) {
                    StartTitle(stringResource(R.string.settings_start_may_title), Modifier.semantics { heading() })
                    StartLead(stringResource(R.string.settings_start_may_lead))
                    StartMay()
                }
                Page.SignIn -> StartFrame(send, centred = true, footer = {
                    StartPlain(stringResource(R.string.settings_start_choose_computer), { send(Action.Go(Page.Connect)) })
                }) {
                    StartTitle(stringResource(R.string.settings_start_choose_sign_in), Modifier.semantics { heading() })
                    StartLead(stringResource(R.string.settings_start_sign_in_intro))
                    signIn()
                }
                Page.Connect -> StartFrame(send, centred = true, footer = {
                    StartPrimary(stringResource(R.string.settings_start_connect_scan), { send(Action.Asked(Request.Scan)) })
                    StartQuiet(stringResource(R.string.settings_start_connect_link), { send(Action.Go(Page.Link)) })
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        StartPlain(stringResource(R.string.settings_start_connect_address), { send(Action.Asked(Request.EnterAddress)) })
                        StartPlain(stringResource(R.string.settings_start_later), { send(Action.LookAroundTapped) })
                    }
                }) {
                    RhoOrbAtWork(RhoOrbWork.Thinking, ink = OpenCodeTheme.colors.text, ball = OpenCodeTheme.colors.orb, size = 132.dp)
                    Spacer(Modifier.height(4.dp))
                    StartTitle(stringResource(R.string.settings_start_connect_title), Modifier.semantics { heading() })
                    StartLead(stringResource(R.string.settings_start_connect_intro))
                    if (computers != null) {
                        Text(
                            stringResource(R.string.settings_start_connect_signed_in), style = OpenCodeTextStyles.callout, color = OpenCodeTheme.colors.text, textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth().clip(CARD).background(startFill).padding(horizontal = 16.dp, vertical = 12.dp),
                        )
                        computers()
                    }
                }
                Page.Link -> StartFrame(send, centred = true, footer = {
                    StartPrimary(stringResource(R.string.settings_start_link_send), { send(Action.Asked(Request.SendLink)) })
                    StartQuiet(stringResource(R.string.settings_start_link_scan), { send(Action.Asked(Request.Scan)) })
                    StartPlain(stringResource(R.string.settings_start_later), { send(Action.LookAroundTapped) })
                }) {
                    StartTitle(stringResource(R.string.settings_start_link_title), Modifier.semantics { heading() })
                    StartLead(stringResource(R.string.settings_start_link_intro))
                    Text("rhobear.ai/openrho", style = OpenCodeTextStyles.title3, color = OpenCodeTheme.colors.accent)
                }
            }
        }
    }
}

/** Back, the words (they scroll when they don't fit), and what to press at the bottom. */
@Composable
private fun StartFrame(
    send: (Action) -> Unit,
    centred: Boolean = false,
    /** Which of the first start's steps this is; Skip goes on to how to start. */
    step: Int? = null,
    footer: @Composable ColumnScope.() -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 4.dp), contentAlignment = Alignment.CenterStart) {
            StartBack({ send(Action.Back) })
            if (step != null) {
                StartBeads(step, Modifier.align(Alignment.Center))
                if (step == 1) StartPlain(stringResource(R.string.settings_start_skip), { send(Action.Go(Page.Choose)) }, Modifier.align(Alignment.CenterEnd))
            }
        }
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(horizontal = 24.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp, if (centred) Alignment.CenterVertically else Alignment.Top),
                horizontalAlignment = Alignment.CenterHorizontally,
                content = content,
            )
        }
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(top = 8.dp, bottom = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            content = footer,
        )
    }
}

@Composable
internal fun StartJobs(state: StartFeature.State, catalog: StartCatalog, send: (Action) -> Unit) {
    val said = state.said()
    Pairs(catalog.jobs) { job, modifier ->
        StartCard({ send(Action.JobPicked(job.id)) }, modifier, chosen = said.job == job.id) {
            PlaceSign(jobSign(job.id), 52.dp, OpenCodeTheme.colors.text, Modifier.align(Alignment.CenterHorizontally))
            Text(job.name, style = strong(16), color = OpenCodeTheme.colors.text, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        }
    }
    StartNote(stringResource(R.string.settings_start_job_note))
}

/** Two to a row, the last alone at full width; rows of one at the large text sizes. */
@Composable
internal fun <T> Pairs(items: List<T>, item: @Composable (T, Modifier) -> Unit) {
    val across = if (LocalDensity.current.fontScale > 1.5f) 1 else 2
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (row in items.chunked(across)) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (one in row) item(one, Modifier.weight(1f))
        }
    }
}

/** What was asked, the answer and where it was found. */
@Composable
internal fun StartAnswer(sample: StartCatalog.Sample, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().clip(CARD).background(startFill).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (sample.ask.isNotEmpty()) Text(sample.ask, style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.secondaryText)
        Text(sample.results.first().says, style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.text)
        Text(sample.results.joinToString("   ") { it.site }, style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.accent)
    }
}

@Composable
internal fun StartHands(state: StartFeature.State, catalog: StartCatalog, send: (Action) -> Unit) {
    val ours = listOf(
        Triple("imagine", "Imagine", R.string.settings_start_hand_pictures), Triple("search", "Search", R.string.settings_start_hand_search),
        Triple("speech", "Voice", R.string.settings_start_hand_voice), Triple("shaperho", "ShapeRho", R.string.settings_start_hand_prints),
        Triple("deskrho", "DeskRho", R.string.settings_start_hand_phone),
    )
    val common = listOf(
        Triple("mail", "Gmail", R.string.settings_start_hand_mail), Triple("day", "Calendar", R.string.settings_start_hand_day),
        Triple("files", "Drive", R.string.settings_start_hand_files), Triple("code", "GitHub", R.string.settings_start_hand_code),
    )
    val hands = state.said().hands
    for ((heading, list) in listOf(R.string.settings_start_hands_ours to ours, R.string.settings_start_hands_common to common)) {
        StartHeading(stringResource(heading))
        Pairs(list) { (icon, name, does), modifier ->
            val picked = name in hands
            StartCard({ send(Action.HandTapped(name)) }, modifier, chosen = picked, padding = 10.dp) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (list === ours) StartPicture(catalog.icons[icon], null, Modifier.size(32.dp)) else StartGlyph(icon)
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(does), style = strong(15).copy(lineHeight = 19.sp), color = OpenCodeTheme.colors.text)
                        Text(name, style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.secondaryText)
                    }
                    Box(
                        Modifier.size(20.dp).clip(RoundedCornerShape(6.dp)).background(if (picked) OpenCodeTheme.colors.accent else OpenCodeTheme.colors.tertiaryText.copy(alpha = 0.25f)),
                        contentAlignment = Alignment.Center,
                    ) { if (picked) OpenCodeIcon(SFSymbol.Checkmark, contentDescription = null, size = 13.dp, tint = OpenCodeTheme.colors.canvas) }
                }
            }
        }
    }
    StartNote(if (hands.isEmpty()) stringResource(R.string.settings_start_hands_note) else stringResource(R.string.settings_start_hands_picked, hands.size))
}

@Composable
internal fun StartHeading(text: String, modifier: Modifier = Modifier) {
    Text(text, style = strong(14), color = OpenCodeTheme.colors.secondaryText, modifier = modifier.fillMaxWidth().padding(start = 4.dp).semantics { heading() })
}

private val glyphs = mapOf("mail" to SFSymbol.EnvelopeBadge, "day" to SFSymbol.Calendar, "files" to SFSymbol.Folder)

@Composable
private fun StartGlyph(hand: String) {
    Box(Modifier.size(32.dp).clip(RoundedCornerShape(8.dp)).background(OpenCodeTheme.colors.tertiaryText.copy(alpha = 0.18f)), contentAlignment = Alignment.Center) {
        val symbol = glyphs[hand]
        if (symbol != null) OpenCodeIcon(symbol, contentDescription = null, size = 18.dp, tint = OpenCodeTheme.colors.text)
        else TemplateAssetImage("mcp-github", Modifier.size(18.dp), tint = OpenCodeTheme.colors.text)
    }
}

/** A tile with the first letter, for what has no picture of ours. */
@Composable
internal fun StartLetter(letter: String, size: Int, ground: Color = OpenCodeTheme.colors.canvas) {
    Box(Modifier.size(size.dp).clip(RoundedCornerShape((size / 4).dp)).background(ground), contentAlignment = Alignment.Center) {
        Text(letter, style = OpenCodeTextStyles.headline, color = OpenCodeTheme.colors.accent)
    }
}
