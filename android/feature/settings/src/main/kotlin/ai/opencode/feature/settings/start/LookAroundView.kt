package ai.opencode.feature.settings.start

import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.ThisDevice
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.start.StartFeature.Action
import ai.opencode.feature.settings.start.StartFeature.Request
import ai.opencode.feature.settings.start.StartFeature.Tab
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import kotlin.math.absoluteValue

/** Chat, Look around, You: the app's three places, at the bottom. */
@Composable
fun StartTabBar(tab: Tab, onPick: (Tab) -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    val tabs = listOf(
        Triple(Tab.Chat, SFSymbol.SquareAndPencil, R.string.settings_start_tab_chat),
        Triple(Tab.Look, SFSymbol.Magnifyingglass, R.string.settings_start_tab_look),
        Triple(Tab.You, SFSymbol.Gearshape, R.string.settings_start_tab_you),
    )
    Column(modifier.fillMaxWidth().background(colors.canvas)) {
        HorizontalDivider(color = colors.border)
        Row(Modifier.fillMaxWidth().navigationBarsPadding().selectableGroup()) {
            for ((place, symbol, name) in tabs) {
                val here = place == tab
                Column(
                    Modifier.weight(1f).heightIn(min = 52.dp).selectable(here, role = Role.Tab) { onPick(place) }.padding(vertical = 6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
                ) {
                    OpenCodeIcon(symbol, contentDescription = null, size = 20.dp, tint = if (here) colors.accent else colors.secondaryText)
                    Text(
                        stringResource(name), style = OpenCodeTextStyles.footnote, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        fontWeight = if (here) FontWeight.SemiBold else FontWeight.Normal, color = if (here) colors.accent else colors.secondaryText,
                    )
                }
            }
        }
    }
}

private val shelves = listOf(
    Triple("imagine", "imagine", "Imagine"), Triple("voice", "speech", "Voice"), Triple("search", "search", "Search"),
    Triple("vision", "sight", "Vision"), Triple("3d", "shaperho", "3D"), Triple("servers", "servers", "Servers"),
)

/** Look around: our tools, each with real results, and everything OpenRho works with. No price, nothing to buy. */
@Composable
fun LookAroundView(state: StartFeature.State, catalog: StartCatalog?, hasComputer: Boolean, send: (Action) -> Unit, modifier: Modifier = Modifier) {
    val open = catalog?.cards?.firstOrNull { it.id == state.openCard }
    BackHandler(enabled = open != null || state.shelf != null) { send(if (open != null) Action.CardTapped(null) else Action.ShelfPicked(null)) }
    BoxWithConstraints(modifier.fillMaxSize().background(OpenCodeTheme.colors.canvas).statusBarsPadding(), contentAlignment = Alignment.TopCenter) {
        val edgeToEdge = maxWidth
        Column(Modifier.widthIn(max = 900.dp).fillMaxSize()) {
            if (catalog == null) return@Column
            if (open != null) {
                StartBack({ send(Action.CardTapped(null)) }, Modifier.padding(4.dp))
                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    if (open.page != null) Shelf(open.page, state, catalog, hasComputer, send) else CardPage(open, hasComputer, send)
                }
                return@Column
            }
            Text(
                stringResource(R.string.settings_start_tab_look), style = OpenCodeTextStyles.title1, color = OpenCodeTheme.colors.strongText,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 12.dp).semantics { heading() },
            )
            Row(
                Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 20.dp).selectableGroup(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Chip(stringResource(R.string.settings_start_shelf_all), null, state.shelf == null) { send(Action.ShelfPicked(null)) }
                for ((id, icon, name) in shelves) Chip(name, catalog.icons[icon], state.shelf == id) { send(Action.ShelfPicked(id)) }
            }
            if (state.shelf != null) {
                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Shelf(state.shelf, state, catalog, hasComputer, send)
                }
            } else {
                Everything(state, catalog, edgeToEdge, send)
            }
        }
    }
}

@Composable
private fun Chip(name: String, icon: String?, chosen: Boolean, onPick: () -> Unit) {
    val colors = OpenCodeTheme.colors
    Row(
        Modifier.heightIn(min = 48.dp).clip(CircleShape).background(if (chosen) colors.accent.copy(alpha = 0.12f) else startFill)
            .selectable(chosen, role = Role.Tab, onClick = onPick).padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        icon?.let { StartPicture(it, null, Modifier.size(26.dp)) }
        Text(name, style = OpenCodeTextStyles.subheadline.copy(fontWeight = FontWeight.SemiBold), color = if (chosen) colors.accent else colors.text)
    }
}

@Composable
private fun Everything(state: StartFeature.State, catalog: StartCatalog, edgeToEdge: Dp, send: (Action) -> Unit) {
    val colors = OpenCodeTheme.colors
    val hint = stringResource(R.string.settings_start_find)
    BasicTextField(
        value = state.query, onValueChange = { send(Action.QueryChanged(it)) }, singleLine = true,
        textStyle = OpenCodeTextStyles.body.copy(color = colors.text), cursorBrush = SolidColor(colors.accent),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 10.dp).semantics { contentDescription = hint },
        decorationBox = { field ->
            Row(
                Modifier.clip(CircleShape).background(startFill).heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                OpenCodeIcon(SFSymbol.Magnifyingglass, contentDescription = null, size = 16.dp, tint = colors.secondaryText)
                Box(Modifier.weight(1f)) {
                    if (state.query.isEmpty()) Text(hint, style = OpenCodeTextStyles.body, color = colors.secondaryText)
                    field()
                }
            }
        },
    )
    val kinds = listOf(
        null to R.string.settings_start_kind_all, StartCatalog.Kind.ours to R.string.settings_start_kind_ours, StartCatalog.Kind.models to R.string.settings_start_kind_models,
        StartCatalog.Kind.works to R.string.settings_start_kind_works, StartCatalog.Kind.skills to R.string.settings_start_kind_skills,
    )
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp).selectableGroup()) {
        for ((kind, name) in kinds) {
            val here = kind == state.kind
            Box(Modifier.heightIn(min = 44.dp).selectable(here, role = Role.Tab) { send(Action.KindPicked(kind)) }.padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
                Text(stringResource(name), style = OpenCodeTextStyles.subheadline, fontWeight = if (here) FontWeight.SemiBold else FontWeight.Normal, color = if (here) colors.accent else colors.secondaryText)
            }
        }
    }
    val cards = catalog.cards(state.kind, state.query)
    when {
        cards.isEmpty() -> StartNote(stringResource(R.string.settings_start_find_nothing), Modifier.padding(24.dp))
        state.kind == null && state.query.isBlank() -> Deck(cards, edgeToEdge) { send(Action.CardTapped(it)) }
        else -> LazyVerticalGrid(
            GridCells.Adaptive(160.dp), contentPadding = PaddingValues(20.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
        ) { items(cards, key = { it.id }) { CatalogCard(it, Modifier.height(230.dp)) { send(Action.CardTapped(it.id)) } } }
    }
}

/** The cards float past each other: the one in front is whole, its neighbours stand behind it. */
@Composable
private fun Deck(cards: List<StartCatalog.Card>, edgeToEdge: Dp, onOpen: (String) -> Unit) {
    // Round and round: the last card stands beside the first.
    val turns = 200
    val pager = rememberPagerState(initialPage = cards.size * turns / 2) { cards.size * turns }
    BoxWithConstraints(Modifier.fillMaxHeight().requiredWidth(edgeToEdge), contentAlignment = Alignment.Center) {
        val wide = minOf(248.dp, maxWidth * 0.66f)
        val tall = minOf(330.dp, maxHeight - 24.dp)
        HorizontalPager(
            pager, pageSize = androidx.compose.foundation.pager.PageSize.Fixed(wide), beyondViewportPageCount = 2,
            contentPadding = PaddingValues(horizontal = (maxWidth - wide) / 2), modifier = Modifier.fillMaxWidth(),
        ) { page ->
            val away = (pager.currentPage - page + pager.currentPageOffsetFraction)
            CatalogCard(
                cards[page % cards.size],
                Modifier.zIndex(-away.absoluteValue).graphicsLayer {
                    val far = away.absoluteValue.coerceAtMost(1f)
                    scaleX = 1f - 0.12f * far
                    scaleY = 1f - 0.12f * far
                    translationX = away * size.width * 0.34f
                    rotationZ = -away.coerceIn(-1f, 1f) * 2f
                }.size(wide, tall).shadow(10.dp, CARD),
                solid = true,
            ) { onOpen(cards[page % cards.size].id) }
        }
    }
}

@Composable
private fun CatalogCard(card: StartCatalog.Card, modifier: Modifier = Modifier, solid: Boolean = false, onOpen: () -> Unit) {
    val colors = OpenCodeTheme.colors
    Column(
        modifier.clip(CARD).then(if (solid) Modifier.background(colors.canvas) else Modifier).background(startFill)
            .clickable(role = Role.Button, onClick = onOpen),
    ) {
        Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) { Mark(card, Modifier.fillMaxSize()) }
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                card.badge?.let { StartPicture(it, null, Modifier.size(20.dp)) }
                Text(card.name, style = OpenCodeTextStyles.headline, color = colors.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(card.line, style = OpenCodeTextStyles.footnote, color = colors.secondaryText, minLines = 2, maxLines = 3, overflow = TextOverflow.Ellipsis)
            Text(card.note, style = OpenCodeTextStyles.footnote, color = colors.accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun Mark(card: StartCatalog.Card, modifier: Modifier) {
    if (card.photo != null) StartPicture(card.photo, null, modifier, ContentScale.Crop)
    else if (card.icon != null) StartPicture(card.icon, null, Modifier.size(96.dp))
    else StartLetter(card.letter ?: card.name.take(1), 64)
}

/** A card opened: what it does, and the one thing that really works from a phone: ask your own AI. */
@Composable
private fun CardPage(card: StartCatalog.Card, hasComputer: Boolean, send: (Action) -> Unit) {
    Column(Modifier.widthIn(max = 480.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        if (card.photo != null) StartPicture(card.photo, null, Modifier.fillMaxWidth().aspectRatio(1.3f).clip(CARD), ContentScale.Crop)
        else if (card.icon == null) StartLetter(card.letter ?: card.name.take(1), 64, startFill)
        else Mark(card, Modifier)
        StartTitle(card.name, Modifier.semantics { heading() })
        StartLead(card.line)
        StartLead(
            stringResource(
                when (card.kind) {
                    StartCatalog.Kind.ours -> R.string.settings_start_card_ours
                    StartCatalog.Kind.models -> R.string.settings_start_card_model
                    StartCatalog.Kind.works -> R.string.settings_start_card_works
                    StartCatalog.Kind.skills -> R.string.settings_start_card_skill
                },
            ),
        )
        UseIt(card.name, card.kind == StartCatalog.Kind.models, hasComputer, send)
    }
}

/** With a computer: a chat that asks for it. Without one: the way to connect it. */
@Composable
private fun UseIt(name: String, isModel: Boolean, hasComputer: Boolean, send: (Action) -> Unit) {
    val setUp = stringResource(R.string.settings_start_ask_setup_text, name)
    when {
        !hasComputer -> StartPrimary(stringResource(R.string.settings_start_choose_computer), { send(Action.Go(StartFeature.Page.Connect)) })
        isModel -> StartPrimary(stringResource(R.string.settings_start_ask_model), { send(Action.TabPicked(Tab.Chat)) })
        else -> StartPrimary(stringResource(R.string.settings_start_ask_setup), { send(Action.Asked(Request.Ask(setUp))) })
    }
}

/** One of our own tools: what somebody asked it, what really came out, and more examples a tap away. */
@Composable
private fun Shelf(tool: String, state: StartFeature.State, catalog: StartCatalog, hasComputer: Boolean, send: (Action) -> Unit) {
    val (name, line, by) = when (tool) {
        "imagine" -> Triple("Imagine", R.string.settings_start_imagine_line, R.string.settings_start_made_earlier)
        "voice" -> Triple("Voice", R.string.settings_start_voice_line, null)
        "search" -> Triple("Search", R.string.settings_start_search_line, R.string.settings_start_search_by)
        "vision" -> Triple("Vision", R.string.settings_start_vision_line, R.string.settings_start_vision_by)
        "3d" -> Triple("ShapeRho", R.string.settings_start_print_line, R.string.settings_start_print_by)
        else -> Triple("Servers", R.string.settings_start_servers_line, R.string.settings_start_server_note)
    }
    val samples = catalog.samples(tool)
    val index = state.sampleIndex(tool, catalog)
    Column(Modifier.widthIn(max = 560.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            StartPicture(shelves.first { it.first == tool }.let { catalog.icons[it.second] }, null, Modifier.size(52.dp))
            Column {
                Text(name, style = OpenCodeTextStyles.title2, color = OpenCodeTheme.colors.strongText, modifier = Modifier.semantics { heading() })
                Text(stringResource(line), style = OpenCodeTextStyles.subheadline, color = OpenCodeTheme.colors.secondaryText)
            }
        }
        if (samples.size > 1) Row(Modifier.horizontalScroll(rememberScrollState()).selectableGroup(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            samples.forEachIndexed { at, one -> Chip(one.name, null, at == index) { send(Action.SamplePicked(tool, at)) } }
        }
        samples.getOrNull(index)?.let { Shown(tool, it) }
        if (tool == "servers") Pairs(catalog.sizes) { size, modifier ->
            Column(modifier.clip(CARD).background(startFill).padding(14.dp)) {
                Text(stringResource(R.string.settings_start_servers_size, size.memory), style = OpenCodeTextStyles.headline, color = OpenCodeTheme.colors.text)
                Text(stringResource(R.string.settings_start_servers_size_note, size.cores, size.disk), style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.secondaryText)
            }
        }
        by?.let { StartNote(stringResource(it)) }
        if (tool != "servers") UseIt(name, isModel = false, hasComputer, send)
    }
}

@Composable
private fun Shown(tool: String, sample: StartCatalog.Sample) {
    val colors = OpenCodeTheme.colors
    val links = LocalUriHandler.current
    if (tool != "voice") Column(Modifier.fillMaxWidth().clip(CARD).background(colors.accent.copy(alpha = 0.1f)).padding(14.dp)) {
        Text(stringResource(R.string.settings_start_you_ask), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
        Text(sample.ask, style = OpenCodeTextStyles.callout, color = colors.text)
    }
    when (tool) {
        "voice" -> {
            StartVoice(sample)
            Text("“${sample.text}”", style = OpenCodeTextStyles.callout, color = colors.text)
            StartNote(stringResource(R.string.settings_start_voice_by, sample.voice.orEmpty(), sample.kind.orEmpty()))
        }
        "search" -> for (found in sample.results) Column(
            Modifier.fillMaxWidth().clip(CARD).background(startFill).clickable(role = Role.Button) { runCatching { links.openUri(found.url) } }.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(found.says, style = OpenCodeTextStyles.callout, color = colors.text)
            Text(found.site, style = OpenCodeTextStyles.footnote, color = colors.accent)
        }
        else -> {
            for (file in sample.files) StartPicture(file, sample.title, Modifier.fillMaxWidth().aspectRatio(1.25f).clip(CARD), ContentScale.Crop)
            sample.text?.let { Text(plain(it), style = OpenCodeTextStyles.callout, color = colors.text) }
        }
    }
}

/** The model's own words without its markup. */
internal fun plain(text: String): String = text.replace("**", "").replace(Regex("(?m)^\\s*\\*\\s+"), "• ")

/** Chat before there is a computer: a sample to look at, the way to an own one, and to a model on this phone where one can run. */
@Composable
fun SampleChatView(catalog: StartCatalog?, onConnect: () -> Unit, modifier: Modifier = Modifier, onPhoneModels: (() -> Unit)? = null) {
    val colors = OpenCodeTheme.colors
    Column(modifier.fillMaxSize().background(colors.canvas).statusBarsPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(
            Modifier.weight(1f).widthIn(max = 560.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            StartNote(stringResource(R.string.settings_start_sample_note), Modifier.clip(CARD).background(startFill).padding(10.dp))
            Mine(stringResource(R.string.settings_start_sample_ask))
            Text(stringResource(R.string.settings_start_sample_answer), style = OpenCodeTextStyles.body, color = colors.text)
            val picture = catalog?.samples("imagine")?.firstOrNull { it.id == "imagine-maker" }
            StartPicture(picture?.files?.getOrNull(picture.cover), picture?.short, Modifier.fillMaxWidth().aspectRatio(1.25f).clip(CARD), ContentScale.Crop)
            catalog?.samples("search")?.let { all -> all.firstOrNull { it.id == "search-shop" } ?: all.first() }?.let {
                Mine(it.ask)
                StartAnswer(it.copy(ask = ""))
            }
            Spacer(Modifier.height(4.dp))
        }
        Column(Modifier.widthIn(max = 560.dp).padding(horizontal = 20.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            StartPrimary(stringResource(R.string.settings_start_choose_computer), onConnect)
            onPhoneModels?.let { StartQuiet(stringResource(R.string.settings_phone_models_without_computer, ThisDevice.name), it) }
        }
    }
}

@Composable
private fun Mine(text: String) {
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
        Text(
            text, style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.text,
            modifier = Modifier.widthIn(max = 300.dp).clip(CARD).background(OpenCodeTheme.colors.accent.copy(alpha = 0.12f)).padding(horizontal = 14.dp, vertical = 10.dp),
        )
    }
}
