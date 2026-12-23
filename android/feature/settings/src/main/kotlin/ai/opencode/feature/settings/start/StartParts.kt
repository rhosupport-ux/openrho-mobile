package ai.opencode.feature.settings.start

import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeIconButton
import ai.opencode.core.ui.OpenCodeIconButtonStyle
import ai.opencode.core.ui.OpenCodeShape
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.settings.R
import ai.opencode.server.model.StartAnswers
import android.graphics.BitmapFactory
import android.media.MediaPlayer
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalInspectionMode
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal const val START_FOLDER = "first-start"

/** The kept answers as they are now: a tap changes them, not the state, so a card that shows one follows them itself. */
@Composable
internal fun StartFeature.State.said(): StartAnswers = remember(answers) { answers.flow }.collectAsState().value

/** The samples and cards, read once; null for the moment that takes. */
@Composable
fun rememberStartCatalog(): StartCatalog? {
    val assets = LocalContext.current.applicationContext.assets
    val still = LocalInspectionMode.current
    val read = { StartCatalog.read(assets.open("$START_FOLDER/start.json")) }
    if (still) return remember { read() }
    return produceState<StartCatalog?>(null) { value = withContext(Dispatchers.IO) { read() } }.value
}

/** One of the start's own pictures. */
@Composable
internal fun StartPicture(name: String?, description: String?, modifier: Modifier = Modifier, scale: ContentScale = ContentScale.Fit) {
    val assets = LocalContext.current.applicationContext.assets
    val still = LocalInspectionMode.current
    val read: () -> ImageBitmap? = { name?.let { file -> assets.open("$START_FOLDER/$file").use(BitmapFactory::decodeStream)?.asImageBitmap() } }
    val picture = if (still) remember(name) { read() } else produceState<ImageBitmap?>(null, name) { value = withContext(Dispatchers.IO) { read() } }.value
    Box(modifier) {
        picture?.let { Image(it, contentDescription = description, modifier = Modifier.matchParentSize(), contentScale = scale) }
    }
}

/** Back, in the text's own ink: these pages stand over the app, where nothing sets it for the night. */
@Composable
internal fun StartBack(onBack: () -> Unit, modifier: Modifier = Modifier) {
    CompositionLocalProvider(LocalContentColor provides OpenCodeTheme.colors.text) {
        OpenCodeIconButton(
            symbol = SFSymbol.ChevronBackward, contentDescription = stringResource(ai.opencode.core.R.string.common_back),
            onClick = onBack, style = OpenCodeIconButtonStyle.Standard, modifier = modifier,
        )
    }
}

@Composable
internal fun StartTitle(text: String, modifier: Modifier = Modifier, size: TextUnit = OpenCodeTextStyles.pageTitle.fontSize) {
    Text(text, style = OpenCodeTextStyles.pageTitle.copy(fontSize = size, lineBreak = LineBreak.Heading), color = OpenCodeTheme.colors.strongText, textAlign = TextAlign.Center, modifier = modifier.fillMaxWidth())
}

@Composable
internal fun StartLead(text: String, modifier: Modifier = Modifier) {
    Text(text, style = OpenCodeTextStyles.pageLead.copy(lineBreak = LineBreak.Heading), color = OpenCodeTheme.colors.secondaryText, textAlign = TextAlign.Center, modifier = modifier.fillMaxWidth())
}

@Composable
internal fun StartNote(text: String, modifier: Modifier = Modifier, align: TextAlign = TextAlign.Center) {
    Text(text, style = OpenCodeTextStyles.callout.copy(lineBreak = LineBreak.Heading), color = OpenCodeTheme.colors.secondaryText, textAlign = align, modifier = modifier.fillMaxWidth())
}

@Composable
internal fun StartPrimary(text: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    StartButton(text, OpenCodeTheme.colors.accent, OpenCodeTheme.colors.canvas, onClick, modifier)
}

@Composable
internal fun StartQuiet(text: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    StartButton(text, startFill, OpenCodeTheme.colors.text, onClick, modifier)
}

@Composable
private fun StartButton(text: String, fill: Color, ink: Color, onClick: () -> Unit, modifier: Modifier) {
    Box(
        modifier.fillMaxWidth().heightIn(min = 50.dp).clip(OpenCodeShape.capsule).background(fill)
            .clickable(role = Role.Button, onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
        contentAlignment = Alignment.Center,
    ) { Text(text, style = strong(17), color = ink, textAlign = TextAlign.Center) }
}

/** Words only: Skip, Later, Show me another. */
@Composable
internal fun StartPlain(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, leads: Boolean = false) {
    Row(
        modifier.heightIn(min = 48.dp).clip(OpenCodeShape.control).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 14.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, style = strong(16), color = OpenCodeTheme.colors.accent, textAlign = TextAlign.Center)
        if (leads) OpenCodeIcon(SFSymbol.ChevronRight, contentDescription = null, size = 12.dp, tint = OpenCodeTheme.colors.accent)
    }
}

/** A solid card that is pressed or chosen as one piece. */
@Composable
internal fun StartCard(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    chosen: Boolean? = null,
    padding: Dp = 14.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = OpenCodeTheme.colors
    val fill = if (chosen == true) colors.accent.copy(alpha = 0.18f) else startFill
    Column(
        modifier.clip(CARD).background(fill)
            .then(if (chosen == null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier.selectable(chosen, role = Role.Button, onClick = onClick))
            .padding(padding),
        content = content,
    )
}

/** The house card (`--rb-card`). */
internal val startFill: Color
    @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainerHigh

internal val CARD = RoundedCornerShape(20.dp)

/** What a card or button says first, at the drawing's size. */
internal fun strong(size: Int) = OpenCodeTextStyles.headline.copy(fontSize = size.sp, fontWeight = FontWeight.SemiBold)

/** Picture, name and what it means, in one row. */
@Composable
internal fun StartRow(
    icon: @Composable () -> Unit,
    title: String,
    note: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    chosen: Boolean? = null,
    trailing: SFSymbol? = SFSymbol.ChevronRight,
) {
    StartCard(onClick, modifier.fillMaxWidth(), chosen, padding = 16.dp) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            icon()
            Column(Modifier.weight(1f)) {
                Text(title, style = strong(17), color = OpenCodeTheme.colors.text)
                note?.let { Text(it, style = OpenCodeTextStyles.subheadline, color = OpenCodeTheme.colors.secondaryText) }
            }
            trailing?.let { OpenCodeIcon(it, contentDescription = null, size = 14.dp, tint = OpenCodeTheme.colors.secondaryText) }
        }
    }
}

/** What a voice said: play, its loudness as bars, the seconds left. */
@Composable
internal fun StartVoice(sample: StartCatalog.Sample, modifier: Modifier = Modifier) {
    val context = LocalContext.current.applicationContext
    var player by remember(sample.id) { mutableStateOf<MediaPlayer?>(null) }
    var played by remember(sample.id) { mutableFloatStateOf(0f) }
    var isPlaying by remember(sample.id) { mutableStateOf(false) }
    DisposableEffect(sample.id) { onDispose { player?.release() } }
    LaunchedEffect(isPlaying, sample.id) {
        while (isPlaying) withFrameNanos { player?.let { if (it.duration > 0) played = it.currentPosition / it.duration.toFloat() } }
    }
    val toggle = {
        val current = player
        when {
            current == null -> context.assets.openFd("$START_FOLDER/${sample.files.first()}").use { file ->
                player = MediaPlayer().apply {
                    setDataSource(file.fileDescriptor, file.startOffset, file.length)
                    setOnCompletionListener { isPlaying = false; played = 0f }
                    prepare()
                    start()
                }
                isPlaying = true
            }
            isPlaying -> { current.pause(); isPlaying = false }
            else -> { current.start(); isPlaying = true }
        }
    }
    val colors = OpenCodeTheme.colors
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        val label = stringResource(if (isPlaying) R.string.settings_start_pause else R.string.settings_start_play)
        Box(
            Modifier.size(48.dp).clip(CircleShape).background(colors.accent).clickable(role = Role.Button, onClick = toggle).semantics { contentDescription = label },
            contentAlignment = Alignment.Center,
        ) { OpenCodeIcon(if (isPlaying) SFSymbol.PauseFill else SFSymbol.PlayFill, contentDescription = null, size = 20.dp, tint = colors.canvas) }
        Row(Modifier.weight(1f).height(36.dp), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
            sample.loud.forEachIndexed { index, loud ->
                val passed = played > 0f && index <= played * sample.loud.size
                Box(
                    Modifier.weight(1f).widthIn(max = 4.dp).fillMaxHeight(maxOf(loud, 8) / 100f).clip(CircleShape)
                        .background(if (passed) colors.accent else colors.tertiaryText.copy(alpha = 0.45f)),
                )
            }
        }
        Text("0:" + kotlin.math.ceil(sample.seconds * (1 - played)).toInt().toString().padStart(2, '0'), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
    }
}
