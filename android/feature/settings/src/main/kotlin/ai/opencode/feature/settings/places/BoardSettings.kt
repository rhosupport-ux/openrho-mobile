package ai.opencode.feature.settings.places

import ai.opencode.core.ui.chosenPaint
import ai.opencode.core.sharing.shared
import ai.opencode.core.ui.ButtonInk
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.inkEdge
import ai.opencode.feature.settings.R
import android.content.Context
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** My board and the buttons' colour. The board itself, above the choices, is the preview. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun BoardSettings(modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    val look = rememberBoardLook()
    val ink by remember { shared(ButtonInk.key).flow }.collectAsState()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    fun change(to: (BoardLook) -> BoardLook) = shared(BoardLook.key).update(to)
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            if (keep(context, uri)) change { it.copy(picture = true, pictureNumber = it.pictureNumber + 1) }
        }
    }
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(stringResource(R.string.settings_places_board), style = OpenCodeTextStyles.title1, color = colors.strongText, modifier = Modifier.semantics { heading() })
        MagicBoard(Modifier.fillMaxWidth().height(200.dp).clip(RoundedCornerShape(24.dp)))
        Heading(R.string.settings_places_colours)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (world in BoardWorld.entries) Choice(world.title, look.world == world.id, world.daySky[1] to world.nightDots.last()) { change { it.copy(world = world.id) } }
        }
        Heading(R.string.settings_places_dots)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Choice(stringResource(R.string.settings_places_small), !look.bigDots) { change { it.copy(bigDots = false) } }
            Choice(stringResource(R.string.settings_places_big), look.bigDots) { change { it.copy(bigDots = true) } }
        }
        Heading(R.string.settings_places_moving)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((pace, name) in listOf(BoardPace.Fast to R.string.settings_places_fast, BoardPace.Slow to R.string.settings_places_slow, BoardPace.Still to R.string.settings_places_still)) {
                Choice(stringResource(name), look.pace == pace) { change { it.copy(pace = pace) } }
            }
        }
        Heading(R.string.settings_places_behind)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Choice(stringResource(R.string.settings_places_sky), !look.picture) { change { it.copy(picture = false) } }
            Choice(stringResource(R.string.settings_places_photo), look.picture) {
                picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            }
        }
        Heading(R.string.settings_places_buttons)
        FlowRow(Modifier.padding(bottom = 24.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((choice, name) in listOf(ButtonInk.Black to R.string.settings_places_black, ButtonInk.Silver to R.string.settings_places_silver)) {
                Choice(stringResource(name), ink == choice) { shared(ButtonInk.key).set(choice) }
            }
        }
    }
}

@Composable
private fun Heading(name: Int) = Text(
    stringResource(name), style = OpenCodeTextStyles.headline, color = OpenCodeTheme.colors.text,
    modifier = Modifier.padding(top = 6.dp).semantics { heading() },
)

@Composable
private fun Choice(name: String, chosen: Boolean, swatch: Pair<Color, Color>? = null, onPick: () -> Unit) {
    val colors = OpenCodeTheme.colors
    val paint = chosenPaint()
    androidx.compose.foundation.layout.Row(
        Modifier.heightIn(min = 48.dp).clip(CircleShape).background(if (chosen) paint.fill else colors.text.copy(alpha = 0.06f))
            .then(if (chosen) Modifier.inkEdge(CircleShape, chosen = true) else Modifier).selectable(chosen, role = Role.RadioButton, onClick = onPick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (swatch != null) Box(Modifier.size(20.dp).clip(CircleShape).background(Brush.linearGradient(listOf(swatch.first, swatch.second))))
        Text(name, style = OpenCodeTextStyles.subheadline, fontWeight = if (chosen) FontWeight.Bold else FontWeight.Normal, color = if (chosen) paint.letters else colors.text)
    }
}

/** Copies the chosen picture into the app, so it stays when the gallery's permission goes. */
private suspend fun keep(context: Context, uri: Uri): Boolean = withContext(Dispatchers.IO) {
    runCatching {
        val next = File(context.filesDir, "magic-board-picture.next")
        context.contentResolver.openInputStream(uri)!!.use { from -> next.outputStream().use(from::copyTo) }
        next.renameTo(BoardLook.picture(context.filesDir))
    }.getOrDefault(false)
}
