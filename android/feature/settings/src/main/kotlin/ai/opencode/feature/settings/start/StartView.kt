package ai.opencode.feature.settings.start

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.TemplateAssetImage
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.start.StartFeature.Action
import ai.opencode.feature.settings.start.StartFeature.Page
import ai.opencode.feature.settings.start.StartFeature.Request
import ai.opencode.feature.settings.start.StartFeature.Scene
import ai.rhobear.design.orb.RhoOrbAtWork
import ai.rhobear.design.orb.RhoOrbWork
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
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
            contentKey = { it.page to it.scene },
            transitionSpec = {
                val forward = if (targetState.page.ordinal * 10 + targetState.scene.ordinal >= initialState.page.ordinal * 10 + initialState.scene.ordinal) 1 else -1
                if (reduceMotion) fadeIn(tween(120)) togetherWith fadeOut(tween(80))
                else (fadeIn(tween(300)) + slideInHorizontally(tween(300)) { forward * it / 14 }) togetherWith fadeOut(tween(80))
            },
            modifier = Modifier.widthIn(max = 480.dp).fillMaxSize(),
            label = "start.page",
        ) { shown ->
            when (shown.page) {
                Page.Open -> Unit
                Page.Show -> StartScenes(shown, catalog, reduceMotion, send)
                Page.Choose -> StartFrame(send, centred = true, footer = {
                    StartPlain(stringResource(R.string.settings_start_look), { send(Action.LookAroundTapped) })
                }) {
                    StartTitle(stringResource(R.string.settings_start_choose_title), Modifier.semantics { heading() })
                    Spacer(Modifier.height(8.dp))
                    StartRow(
                        { StartPicture(catalog?.icons?.get("cub"), null, Modifier.size(40.dp)) },
                        stringResource(R.string.settings_start_choose_sign_in),
                        stringResource(R.string.settings_start_choose_sign_in_note),
                        { send(Action.Go(Page.SignIn)) },
                    )
                    StartRow(
                        { StartPicture(catalog?.icons?.get("driverho"), null, Modifier.size(40.dp)) },
                        stringResource(R.string.settings_start_choose_computer),
                        stringResource(R.string.settings_start_choose_computer_note),
                        { send(Action.Go(Page.Connect)) },
                    )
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
                    RhoOrbAtWork(RhoOrbWork.Thinking, ink = OpenCodeTheme.colors.text, ball = OpenCodeTheme.colors.accent, size = 132.dp)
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
    header: @Composable () -> Unit = {},
    footer: @Composable ColumnScope.() -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 4.dp), contentAlignment = Alignment.CenterStart) {
            StartBack({ send(Action.Back) })
            header()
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
private fun StartScenes(state: StartFeature.State, catalog: StartCatalog?, reduceMotion: Boolean, send: (Action) -> Unit) {
    val swipe = Modifier.pointerInput(Unit) {
        var moved = 0f
        detectHorizontalDragGestures(onDragStart = { moved = 0f }, onDragEnd = {
            if (moved < -60.dp.toPx()) send(Action.Next) else if (moved > 60.dp.toPx()) send(Action.Back)
        }) { _, by -> moved += by }
    }
    Box(swipe) {
        StartFrame(
            send,
            header = {
                val step = stringResource(R.string.settings_start_step, state.scene.ordinal + 1, Scene.entries.size)
                Row(Modifier.align(Alignment.Center).semantics { contentDescription = step }, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    for (scene in Scene.entries) {
                        val here = scene == state.scene
                        Box(
                            Modifier.size(width = if (here) 20.dp else 6.dp, height = 6.dp).clip(CircleShape)
                                .background(if (here) OpenCodeTheme.colors.accent else OpenCodeTheme.colors.tertiaryText.copy(alpha = 0.45f)),
                        )
                    }
                }
                StartPlain(stringResource(R.string.settings_start_skip), { send(Action.Go(Page.Choose)) }, Modifier.align(Alignment.CenterEnd))
            },
            footer = { StartPrimary(stringResource(R.string.settings_start_next), { send(Action.Next) }) },
        ) {
            val (title, lead) = words(state.scene)
            StartTitle(stringResource(title), Modifier.semantics { heading() }, size = 27.sp)
            lead?.let { StartLead(stringResource(it)) }
            Spacer(Modifier.weight(1f))
            if (catalog != null) when (state.scene) {
                Scene.Job -> StartJobs(state, catalog, send)
                Scene.Tools -> StartTools(state, catalog, send)
                Scene.Models -> StartModels(state, catalog, send)
                Scene.Keep -> StartKeep(state, reduceMotion, send)
                Scene.Hands -> StartHands(state, catalog, send)
                Scene.Server -> StartServer(catalog, reduceMotion)
            }
            Spacer(Modifier.weight(1f))
        }
    }
}

private fun words(scene: Scene): Pair<Int, Int?> = when (scene) {
    Scene.Job -> R.string.settings_start_job_title to R.string.settings_start_job_intro
    Scene.Tools -> R.string.settings_start_tools_title to null
    Scene.Models -> R.string.settings_start_models_title to R.string.settings_start_models_intro
    Scene.Keep -> R.string.settings_start_keep_title to null
    Scene.Hands -> R.string.settings_start_hands_title to R.string.settings_start_hands_intro
    Scene.Server -> R.string.settings_start_server_title to R.string.settings_start_server_intro
}

@Composable
internal fun StartJobs(state: StartFeature.State, catalog: StartCatalog, send: (Action) -> Unit) {
    val said = state.said()
    Pairs(catalog.jobs) { job, modifier ->
        StartCard({ send(Action.JobPicked(job.id)) }, modifier, chosen = said.job == job.id) {
            StartPicture(job.icon, null, Modifier.size(60.dp).align(Alignment.CenterHorizontally))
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

@Composable
private fun StartTools(state: StartFeature.State, catalog: StartCatalog, send: (Action) -> Unit) {
    val tools = listOf(
        Triple("imagine", "imagine", R.string.settings_start_tool_picture),
        Triple("search", "search", R.string.settings_start_tool_search),
        Triple("voice", "speech", R.string.settings_start_tool_voice),
    )
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((id, icon, name) in tools) StartCard({ send(Action.ToolPicked(id)) }, Modifier.weight(1f), chosen = state.tool == id, padding = 8.dp) {
            Row(Modifier.fillMaxWidth().heightIn(min = 32.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)) {
                if (LocalDensity.current.fontScale <= 1.3f) StartPicture(catalog.icons[icon], null, Modifier.size(24.dp))
                Text(
                    stringResource(name), style = OpenCodeTextStyles.subheadline.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, softWrap = false,
                    color = if (state.tool == id) OpenCodeTheme.colors.accent else OpenCodeTheme.colors.text,
                )
            }
        }
    }
    val tool = state.tool.takeIf { picked -> tools.any { it.first == picked } } ?: "imagine"
    val index = state.sampleIndex(tool, catalog)
    val sample = catalog.samples(tool)[index]
    when (tool) {
        "imagine" -> {
            StartPicture(sample.files[sample.cover], sample.short, Modifier.fillMaxWidth().aspectRatio(1.25f).clip(CARD), ContentScale.Crop)
            StartNote(stringResource(R.string.settings_start_asked_for, sample.short ?: sample.title))
        }
        "search" -> {
            StartAnswer(sample)
            StartNote(stringResource(R.string.settings_start_found_note))
        }
        else -> {
            Column(Modifier.fillMaxWidth().clip(CARD).background(startFill).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                StartVoice(sample)
                Text("“${sample.text}”", style = OpenCodeTextStyles.callout, color = OpenCodeTheme.colors.text)
            }
            StartNote(stringResource(R.string.settings_start_voice_note, sample.voice.orEmpty()))
        }
    }
    StartPlain(
        stringResource(R.string.settings_start_another),
        { send(Action.SamplePicked(tool, (index + 1) % catalog.samples(tool).size)) },
        leads = true,
    )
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
private fun StartModels(state: StartFeature.State, catalog: StartCatalog, send: (Action) -> Unit) {
    val rows = listOf(
        listOf("ours", "cub") to (R.string.settings_start_brain_ours to R.string.settings_start_brain_ours_note),
        listOf("key", "key") to (R.string.settings_start_brain_key to R.string.settings_start_brain_key_note),
        listOf("here", "machines") to (R.string.settings_start_brain_here to R.string.settings_start_brain_here_note),
    )
    for ((ids, words) in rows) {
        val chosen = state.brain == ids[0]
        StartRow(
            { StartPicture(catalog.icons[ids[1]], null, Modifier.size(40.dp)) },
            stringResource(words.first), stringResource(words.second), { send(Action.BrainPicked(ids[0])) },
            chosen = chosen, trailing = if (chosen) SFSymbol.Checkmark else null,
        )
    }
}

/** The person's own computer, and the one thing that leaves it: the message, to the model they picked. */
@Composable
private fun StartKeep(state: StartFeature.State, reduceMotion: Boolean, send: (Action) -> Unit) {
    val colors = OpenCodeTheme.colors
    val gone = remember { Animatable(0f) }
    LaunchedEffect(state.sent) {
        if (state.sent == 0 || reduceMotion) return@LaunchedEffect
        gone.snapTo(0f)
        gone.animateTo(1f, tween(900))
        gone.animateTo(0f, tween(250))
    }
    val action = stringResource(R.string.settings_start_keep_action)
    Box(
        Modifier.fillMaxWidth().height(270.dp).clip(CARD).clickable(role = Role.Button, onClickLabel = action) { send(Action.MessageSent) }
            .semantics { contentDescription = action },
    ) {
        Column(Modifier.align(Alignment.BottomStart).padding(start = 8.dp, bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(
                Modifier.size(width = 264.dp, height = 176.dp).clip(RoundedCornerShape(topStart = 12.dp, topEnd = 12.dp)).background(colors.text).padding(7.dp)
                    .clip(RoundedCornerShape(6.dp)).background(colors.canvas),
            ) {
                Column(Modifier.width(62.dp).fillMaxHeight().background(startFill).padding(8.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    for (line in 0..3) Box(
                        Modifier.fillMaxWidth().height(6.dp).clip(CircleShape)
                            .background(if (line == 0) colors.accent.copy(alpha = 0.6f) else colors.tertiaryText.copy(alpha = 0.3f)),
                    )
                }
                Column(Modifier.weight(1f).padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (wide in listOf(0.62f, 0.4f, 0.7f, 0.46f).withIndex()) Box(
                        Modifier.align(if (wide.index % 2 == 0) Alignment.Start else Alignment.End).fillMaxWidth(wide.value).height(12.dp).clip(CircleShape)
                            .background(if (wide.index % 2 == 0) startFill else colors.accent.copy(alpha = 0.18f)),
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        repeat(3) { OpenCodeIcon(SFSymbol.Folder, contentDescription = null, size = 22.dp, tint = colors.accent) }
                    }
                }
            }
            Box(Modifier.size(width = 292.dp, height = 9.dp).clip(RoundedCornerShape(bottomStart = 9.dp, bottomEnd = 9.dp)).background(colors.secondaryText))
        }
        val dots = colors.secondaryText
        Canvas(Modifier.matchParentSize()) {
            val way = androidx.compose.ui.graphics.Path().apply {
                moveTo(size.width - 146.dp.toPx(), 74.dp.toPx())
                quadraticTo(size.width - 142.dp.toPx(), 32.dp.toPx(), size.width - 64.dp.toPx(), 32.dp.toPx())
            }
            drawPath(way, dots, style = androidx.compose.ui.graphics.drawscope.Stroke(
                width = 2.dp.toPx(), cap = androidx.compose.ui.graphics.StrokeCap.Round,
                pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(0.1f, 6.dp.toPx())),
            ))
        }
        Box(Modifier.align(Alignment.TopEnd).padding(4.dp).size(56.dp).clip(CircleShape).background(colors.accent.copy(alpha = 0.12f)), contentAlignment = Alignment.Center) {
            OpenCodeIcon(SFSymbol.Eye, contentDescription = null, size = 24.dp, tint = colors.accent)
        }
        if (gone.value > 0f) Box(
            Modifier.align(Alignment.TopEnd).offset(x = (-18).dp - 100.dp * (1 - gone.value), y = 18.dp + 90.dp * (1 - gone.value) * (1 - gone.value))
                .graphicsLayer { alpha = minOf(1f, gone.value * 5) }.size(28.dp).clip(CircleShape).background(colors.accent),
            contentAlignment = Alignment.Center,
        ) { OpenCodeIcon(SFSymbol.SquareAndPencil, contentDescription = null, size = 14.dp, tint = colors.canvas) }
    }
    StartLead(stringResource(R.string.settings_start_keep_note))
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

@Composable
private fun StartServer(catalog: StartCatalog, reduceMotion: Boolean) {
    val done = listOf(R.string.settings_start_server_report, R.string.settings_start_server_photos, R.string.settings_start_server_site)
    val shown = remember { Animatable(if (reduceMotion) done.size.toFloat() else 0f) }
    LaunchedEffect(Unit) { if (!reduceMotion) shown.animateTo(done.size.toFloat(), tween(2400, delayMillis = 400)) }
    val colors = OpenCodeTheme.colors
    Row(Modifier.fillMaxWidth().padding(vertical = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.weight(0.42f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.size(width = 104.dp, height = 7.dp).clip(RoundedCornerShape(topStart = 6.dp, topEnd = 6.dp)).background(colors.text))
                Box(Modifier.size(width = 116.dp, height = 7.dp).clip(RoundedCornerShape(bottomStart = 6.dp, bottomEnd = 6.dp)).background(colors.secondaryText))
            }
            StartNote(stringResource(R.string.settings_start_server_shut))
        }
        // The work goes on over there: a dot runs along the wire as each thing gets done.
        val wire = colors.accent
        Canvas(Modifier.size(width = 36.dp, height = 10.dp)) {
            val y = size.height / 2
            for (step in 0..4) drawCircle(wire, 1.dp.toPx(), Offset((2 + step * 6).dp.toPx(), y))
            val run = if (shown.value >= done.size) 1f else shown.value % 1f
            drawCircle(wire, 4.dp.toPx(), Offset(size.width * run.coerceIn(0.1f, 0.88f), y))
        }
        Column(Modifier.weight(0.58f).clip(CARD).background(startFill).padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            StartPicture(catalog.icons["servers"], null, Modifier.size(44.dp).align(Alignment.CenterHorizontally))
            for ((index, line) in done.withIndex()) Row(
                Modifier.alpha((shown.value - index).coerceIn(0f, 1f)),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                OpenCodeIcon(SFSymbol.Checkmark, contentDescription = null, size = 14.dp, tint = if (colors.isDark) Color(0xFF8DE4AB) else Color(0xFF13703B)) // the house look's green
                Text(stringResource(line), style = OpenCodeTextStyles.subheadline, color = colors.text)
            }
        }
    }
    StartLead(stringResource(R.string.settings_start_server_note))
}
