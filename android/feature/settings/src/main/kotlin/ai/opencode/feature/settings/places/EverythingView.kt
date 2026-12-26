package ai.opencode.feature.settings.places

import ai.opencode.core.sharing.shared
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeIconButton
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.buttonPaint
import ai.opencode.core.ui.inkEdge
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.start.LookAroundView
import ai.opencode.feature.settings.start.StartFeature
import ai.opencode.feature.settings.start.StartFeature.Action
import ai.opencode.feature.settings.start.StartFeature.Open
import ai.opencode.feature.settings.start.StartFeature.Part
import ai.opencode.feature.settings.start.rememberStartCatalog
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

/** The fill of a card standing over the board. */
@Composable
fun placeCard(): Color = OpenCodeTheme.colors.canvas.copy(alpha = 0.92f)

private val tileShape = RoundedCornerShape(20.dp)

/**
 * The folder that opens over the Magic Board: everything we make, in three parts, with a search. A tile opens what it
 * names; held, it goes into the bar or out of it. [onApp] has the targets that live elsewhere in the app.
 */
@Composable
fun EverythingView(
    state: StartFeature.State,
    hasComputer: Boolean,
    send: (Action) -> Unit,
    onApp: (TileTarget) -> Unit,
    you: @Composable () -> Unit,
    modifier: Modifier = Modifier,
) {
    val open = state.open
    BackHandler(enabled = open == null) { send(Action.TabPicked(StartFeature.Tab.Everything)) }
    if (open != null) {
        // A shelf or a card goes back to what it was opened from; after that, to the tiles.
        BackHandler { send(Action.Opened(null)) }
        Column(modifier.fillMaxSize().background(OpenCodeTheme.colors.canvas).statusBarsPadding().consumeWindowInsets(WindowInsets.statusBars)) {
            OpenCodeIconButton(onClick = { send(Action.Opened(null)) }) {
                OpenCodeIcon(SFSymbol.ChevronBackward, contentDescription = stringResource(R.string.settings_places_back), size = 22.dp, tint = OpenCodeTheme.colors.text)
            }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                when (open) {
                    Open.Catalog -> LookAroundView(state, rememberStartCatalog(), hasComputer, send)
                    Open.You -> you()
                    Open.Board -> BoardSettings()
                }
            }
        }
        return
    }

    val words = state.query.trim()
    val all = tiles.map { it to (it.words() to stringResource(it.line)) }
    val shown = all.filter { (tile, text) ->
        if (words.isEmpty()) tile.part == state.part
        else text.first.contains(words, ignoreCase = true) || text.second.contains(words, ignoreCase = true)
    }
    val pins by remember { shared(BarPins.key).flow }.collectAsState()
    var said by rememberSaveable { mutableStateOf("") }
    val pinned = stringResource(R.string.settings_places_pinned)
    val unpinned = stringResource(R.string.settings_places_unpinned)
    val full = stringResource(R.string.settings_places_bar_full)
    fun pin(tile: Tile) {
        val was = tile.id in pins
        said = if (!BarPins.toggle(tile.id)) full else if (was) unpinned else pinned
    }
    fun tap(tile: Tile) = when (val target = tile.target) {
        is TileTarget.Shelf -> { send(Action.Opened(Open.Catalog)); send(Action.ShelfPicked(target.page)) }
        is TileTarget.Card -> { send(Action.Opened(Open.Catalog)); send(Action.CardTapped(target.id)) }
        TileTarget.Catalog -> send(Action.Opened(Open.Catalog))
        TileTarget.Board -> send(Action.Opened(Open.Board))
        TileTarget.You -> send(Action.Opened(Open.You))
        else -> onApp(target)
    }

    Box(modifier.fillMaxSize().background(OpenCodeTheme.colors.canvas), contentAlignment = Alignment.TopCenter) {
        MagicBoard(Modifier.fillMaxSize())
        Column(Modifier.widthIn(max = 640.dp).fillMaxSize().statusBarsPadding().padding(horizontal = 16.dp)) {
            Text(
                stringResource(R.string.settings_places_everything_title), style = OpenCodeTextStyles.title1, color = OpenCodeTheme.colors.strongText,
                modifier = Modifier.padding(vertical = 12.dp).semantics { heading() },
            )
            if (words.isEmpty()) Parts(state.part) { send(Action.PartPicked(it)) }
            LazyVerticalGrid(
                GridCells.Adaptive(150.dp), Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(shown, key = { it.first.id }) { (tile, text) ->
                    val inBar = tile.id in pins
                    val pinWords = stringResource(if (inBar) R.string.settings_places_take_out else R.string.settings_places_put_in)
                    Column(
                        Modifier.fillMaxWidth().heightIn(min = 132.dp).clip(tileShape).background(placeCard())
                            .combinedClickable(role = Role.Button, onLongClickLabel = pinWords, onLongClick = { pin(tile) }) { tap(tile) }
                            .semantics { customActions = listOf(CustomAccessibilityAction(pinWords) { pin(tile); true }) }
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        PlaceSign(tile.sign, 40.dp, OpenCodeTheme.colors.text)
                        Spacer(Modifier.height(6.dp))
                        Text(text.first, style = OpenCodeTextStyles.headline, color = OpenCodeTheme.colors.strongText)
                        Text(text.second, style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.secondaryText)
                    }
                }
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Text(
                        if (shown.isEmpty()) stringResource(R.string.settings_start_find_nothing) else said.ifEmpty { stringResource(R.string.settings_places_hold) },
                        style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.secondaryText,
                        modifier = Modifier.padding(8.dp).semantics { liveRegion = LiveRegionMode.Polite },
                    )
                }
            }
            Search(state.query) { send(Action.QueryChanged(it)) }
        }
    }
}

@Composable
private fun Parts(here: Part, onPick: (Part) -> Unit) {
    val names = listOf(Part.Make to R.string.settings_places_part_make, Part.Apps to R.string.settings_places_part_apps, Part.Yours to R.string.settings_places_part_yours)
    val paint = buttonPaint()
    Row(Modifier.fillMaxWidth().clip(CircleShape).background(placeCard()).padding(4.dp).selectableGroup()) {
        for ((part, name) in names) {
            val chosen = part == here
            Box(
                Modifier.weight(1f).heightIn(min = 44.dp).clip(CircleShape).background(if (chosen) paint.fill else Color.Transparent)
                    .then(if (chosen) Modifier.inkEdge(CircleShape) else Modifier)
                    .selectable(chosen, role = Role.Tab) { onPick(part) },
                contentAlignment = Alignment.Center,
            ) {
                Text(stringResource(name), style = OpenCodeTextStyles.subheadline, fontWeight = FontWeight.SemiBold, color = if (chosen) paint.letters else OpenCodeTheme.colors.text)
            }
        }
    }
}

@Composable
private fun Search(query: String, onChange: (String) -> Unit) {
    val colors = OpenCodeTheme.colors
    val hint = stringResource(R.string.settings_places_find)
    BasicTextField(
        value = query, onValueChange = onChange, singleLine = true,
        textStyle = OpenCodeTextStyles.body.copy(color = colors.text), cursorBrush = SolidColor(colors.text),
        modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp).semantics { contentDescription = hint },
        decorationBox = { field ->
            Row(
                Modifier.clip(CircleShape).background(placeCard()).heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                OpenCodeIcon(SFSymbol.Magnifyingglass, contentDescription = null, size = 18.dp, tint = colors.secondaryText)
                Box(Modifier.weight(1f)) {
                    if (query.isEmpty()) Text(hint, style = OpenCodeTextStyles.body, color = colors.secondaryText)
                    field()
                }
            }
        },
    )
}
