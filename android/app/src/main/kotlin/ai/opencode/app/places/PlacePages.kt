package ai.opencode.app.places

import ai.opencode.app.R
import ai.opencode.core.sharing.shared
import ai.opencode.core.ui.AppearanceColorScheme
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeIconButton
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.ThemeSharedKeys
import ai.opencode.core.ui.buttonPaint
import ai.opencode.core.ui.inkEdge
import ai.opencode.feature.settings.places.MagicBoard
import ai.opencode.feature.settings.places.PlaceSign
import ai.opencode.feature.settings.places.RhoOrb
import ai.opencode.feature.settings.places.placeCard
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

private val cardShape = RoundedCornerShape(18.dp)

/** Home at rest: the board, a greeting, what waits for you and the box to ask in. */
@Composable
fun HomePage(
    listing: Listing,
    /** What their job would ask first; shown until there is a chat. */
    firstJob: String?,
    onFirstJob: (String) -> Unit,
    onMenu: (() -> Unit)?,
    onOpen: (ChatRow) -> Unit,
    onAsk: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = OpenCodeTheme.colors
    val dark = colors.canvas.luminance() < 0.5f
    val hour = LocalTime.now().hour
    val (greeting, ask) = when (hour) {
        in 5..11 -> R.string.app_places_morning to R.string.app_places_build
        in 12..17 -> R.string.app_places_afternoon to R.string.app_places_build
        in 18..22 -> R.string.app_places_evening to R.string.app_places_build
        else -> R.string.app_places_late to R.string.app_places_late_line
    }
    Box(modifier.fillMaxSize().background(colors.canvas), contentAlignment = Alignment.TopCenter) {
        MagicBoard(Modifier.fillMaxSize())
        Column(Modifier.widthIn(max = 640.dp).fillMaxSize().statusBarsPadding().padding(horizontal = 16.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                if (onMenu != null) Menu(onMenu)
                Spacer(Modifier.weight(1f))
                OpenCodeIconButton(onClick = {
                    shared(ThemeSharedKeys.appearanceColorScheme).set(if (dark) AppearanceColorScheme.Light else AppearanceColorScheme.Dark)
                }) {
                    OpenCodeIcon(
                        if (dark) SFSymbol.SunMaxFill else SFSymbol.MoonFill,
                        contentDescription = stringResource(if (dark) R.string.app_places_to_day else R.string.app_places_to_night),
                        size = 20.dp, tint = colors.text,
                    )
                }
            }
            Column(Modifier.weight(1f).fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Text(
                    stringResource(greeting), style = OpenCodeTextStyles.pageTitle, color = colors.strongText, textAlign = TextAlign.Center,
                    modifier = Modifier.semantics { heading() },
                )
                Text(stringResource(ask), style = OpenCodeTextStyles.body, color = colors.secondaryText, textAlign = TextAlign.Center)
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (row in listing.waiting()) Card(row, where = null) { onOpen(row) }
                if (firstJob != null && listing.connected && listing.rows.isEmpty()) {
                    OpenCodePrimaryButton(onClick = { onFirstJob(firstJob) }, modifier = Modifier.fillMaxWidth()) {
                        Text(stringResource(R.string.app_places_first_job, firstJob), textAlign = TextAlign.Center)
                    }
                }
                AskBox(stringResource(R.string.app_places_ask_rho), onAsk)
            }
        }
    }
}

/** Chat: its own threads, by day. */
@Composable
fun ChatPage(listing: Listing, onMenu: () -> Unit, onOpen: (ChatRow) -> Unit, onAsk: () -> Unit, modifier: Modifier = Modifier) {
    val sections = byDay(listing.side(code = false), Instant.now(), ZoneId.systemDefault())
    Page(modifier, stringResource(R.string.app_places_chat), line = null, onMenu, stringResource(R.string.app_places_ask), onAsk) {
        grouped(sections, onOpen) { null }
        if (sections.isEmpty()) item { Note(stringResource(R.string.app_places_no_chats)) }
    }
}

/** Code: the workstation. Terminals, folders and computers, then the threads by what they need. */
@Composable
fun CodePage(
    listing: Listing,
    project: String?,
    computers: Int,
    onMenu: () -> Unit,
    onProject: (String?) -> Unit,
    onTerminals: () -> Unit,
    onProjects: () -> Unit,
    onComputers: () -> Unit,
    onOpen: (ChatRow) -> Unit,
    onAsk: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val chosen = listing.projects.firstOrNull { it.first == project }
    val sections = byState(listing.side(code = true, project = chosen?.first), Section.Done)
    val line = if (listing.connected) stringResource(R.string.app_places_connected, listing.computer) else stringResource(R.string.app_places_connecting, listing.computer)
    val ask = chosen?.let { stringResource(R.string.app_places_new_thread_in, it.second) } ?: stringResource(R.string.app_places_new_thread)
    Page(modifier, stringResource(R.string.app_places_code), line, onMenu, ask, onAsk) {
        item(key = "doors") {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Door("p-running", stringResource(R.string.app_places_terminals), null, onTerminals, Modifier.weight(1f))
                Door("p-folder", stringResource(R.string.app_places_projects), listing.projects.size.takeIf { it > 0 }?.toString(), onProjects, Modifier.weight(1f))
                Door("p-servers", stringResource(R.string.app_places_computers), computers.takeIf { it > 0 }?.toString(), onComputers, Modifier.weight(1f))
            }
        }
        if (listing.projects.size > 1) item(key = "chips") {
            Row(Modifier.horizontalScroll(rememberScrollState()).selectableGroup(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Chip(stringResource(R.string.app_places_all), chosen == null) { onProject(null) }
                for ((directory, name) in listing.projects) Chip(name, chosen?.first == directory) { onProject(directory) }
            }
        }
        grouped(sections, onOpen) { it.project }
        if (sections.isEmpty()) item { Note(stringResource(R.string.app_places_no_threads)) }
    }
}

/** Rho: what needs you and what is under way, across Chat and Code, and a box to ask in. Only real chats. */
@Composable
fun RhoPage(listing: Listing, onCall: (() -> Unit)?, onMenu: () -> Unit, onOpen: (ChatRow) -> Unit, onAsk: () -> Unit, modifier: Modifier = Modifier) {
    val rows = listing.rows.filter { it.needsYou || it.working || it.unread }
    val sections = byState(rows, Section.New)
    val line = stringResource(R.string.app_places_rho_line, listing.rows.count { it.needsYou }, listing.rows.count { it.working })
    val chat = stringResource(R.string.app_places_chat)
    val code = stringResource(R.string.app_places_code)
    Page(modifier, "Rho", line, onMenu, stringResource(R.string.app_places_ask_rho), onAsk) {
        if (onCall != null) item(key = "call") {
            OpenCodePrimaryButton(stringResource(R.string.app_places_call_rho), onCall, Modifier.fillMaxWidth())
        }
        grouped(sections, onOpen) { row -> if (row.code) listOfNotNull(code, row.project).joinToString(", ") else chat }
        if (sections.isEmpty()) item { Note(stringResource(R.string.app_places_nothing_waits)) }
    }
}

/** Code and Rho before there is a computer to work on. */
@Composable
fun ConnectPage(title: String, onConnect: () -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    Column(
        modifier.fillMaxSize().background(colors.canvas).statusBarsPadding().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
    ) {
        Text(title, style = OpenCodeTextStyles.title1, color = colors.strongText, modifier = Modifier.semantics { heading() })
        Text(stringResource(R.string.app_places_needs_computer), style = OpenCodeTextStyles.body, color = colors.secondaryText, textAlign = TextAlign.Center)
        OpenCodePrimaryButton(stringResource(R.string.app_places_connect), onConnect)
    }
}

@Composable
private fun Page(
    modifier: Modifier,
    title: String,
    line: String?,
    onMenu: () -> Unit,
    ask: String,
    onAsk: () -> Unit,
    content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit,
) {
    val colors = OpenCodeTheme.colors
    Box(modifier.fillMaxSize().background(colors.canvas), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 640.dp).fillMaxSize().statusBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Menu(onMenu)
                Spacer(Modifier.width(4.dp))
                Column {
                    Text(title, style = OpenCodeTextStyles.title2, color = colors.strongText, modifier = Modifier.semantics { heading() })
                    line?.let { Text(it, style = OpenCodeTextStyles.footnote, color = colors.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                }
            }
            LazyColumn(
                Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp), content = content,
            )
            Box(Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) { AskBox(ask, onAsk) }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.grouped(
    sections: List<Pair<Section, List<ChatRow>>>,
    onOpen: (ChatRow) -> Unit,
    where: @Composable (ChatRow) -> String?,
) {
    for ((section, rows) in sections) {
        item(key = section.name) {
            Text(
                stringResource(
                    when (section) {
                        Section.NeedsYou -> R.string.app_places_needs_you
                        Section.Working -> R.string.app_places_working
                        Section.New -> R.string.app_places_new
                        Section.Done -> R.string.app_places_done
                        Section.Pinned -> R.string.app_places_pinned
                        Section.Today -> R.string.app_places_today
                        Section.Yesterday -> R.string.app_places_yesterday
                        Section.Earlier -> R.string.app_places_earlier
                    },
                ),
                style = OpenCodeTextStyles.footnote, fontWeight = FontWeight.SemiBold, color = OpenCodeTheme.colors.secondaryText,
                modifier = Modifier.padding(top = 8.dp, start = 4.dp).semantics { heading() },
            )
        }
        items(rows, key = { it.id }) { row -> Card(row, where(row)) { onOpen(row) } }
    }
}

@Composable
private fun Card(row: ChatRow, where: String?, onOpen: () -> Unit) {
    val colors = OpenCodeTheme.colors
    val blue = if (colors.canvas.luminance() < 0.5f) Color(0xFF6FC4FF) else Color(0xFF1F6BFF)
    Row(
        Modifier.fillMaxWidth().heightIn(min = 60.dp).clip(cardShape).background(placeCard()).background(colors.text.copy(alpha = 0.05f))
            .clickable(role = Role.Button, onClick = onOpen).padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (row.working || row.needsYou) RhoOrb(24.dp)
        Column(Modifier.weight(1f)) {
            Text(row.title, style = OpenCodeTextStyles.headline, color = colors.strongText, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val under = listOfNotNull(where, row.words).joinToString(" · ")
            if (under.isNotEmpty()) Text(under, style = OpenCodeTextStyles.footnote, color = colors.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (row.unread) {
            val new = stringResource(R.string.app_places_new)
            Box(Modifier.size(9.dp).clip(CircleShape).background(blue).semantics { contentDescription = new })
        } else Text(time(row.updated), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
    }
}

/** Today's by the clock, older ones by the day. */
private fun time(at: Instant): String {
    val there = at.atZone(ZoneId.systemDefault())
    val today = java.time.LocalDate.now()
    return if (there.toLocalDate() == today) DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).format(there)
    else DateTimeFormatter.ofLocalizedDate(FormatStyle.SHORT).format(there)
}

@Composable
private fun AskBox(words: String, onAsk: () -> Unit) {
    val colors = OpenCodeTheme.colors
    val paint = buttonPaint()
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).clip(RoundedCornerShape(24.dp)).background(placeCard()).background(colors.text.copy(alpha = 0.06f))
            .clickable(role = Role.Button, onClick = onAsk).padding(start = 18.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(words, style = OpenCodeTextStyles.body, color = colors.secondaryText, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
        Box(Modifier.size(40.dp).clip(CircleShape).background(paint.fill).inkEdge(CircleShape), contentAlignment = Alignment.Center) {
            OpenCodeIcon(SFSymbol.ArrowUp, contentDescription = null, size = 18.dp, tint = paint.letters)
        }
    }
}

@Composable
private fun Menu(onMenu: () -> Unit) = OpenCodeIconButton(onClick = onMenu) {
    OpenCodeIcon(SFSymbol.Line3Horizontal, contentDescription = stringResource(R.string.app_places_menu), size = 22.dp, tint = OpenCodeTheme.colors.text)
}

@Composable
private fun Door(sign: String, name: String, count: String?, onOpen: () -> Unit, modifier: Modifier) {
    val colors = OpenCodeTheme.colors
    Column(
        modifier.heightIn(min = 76.dp).clip(cardShape).background(colors.text.copy(alpha = 0.06f)).clickable(role = Role.Button, onClick = onOpen).padding(10.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        PlaceSign(sign, 24.dp, colors.text)
        Text(name, style = OpenCodeTextStyles.subheadline, fontWeight = FontWeight.SemiBold, color = colors.strongText, maxLines = 1, overflow = TextOverflow.Ellipsis)
        count?.let { Text(it, style = OpenCodeTextStyles.footnote, color = colors.secondaryText) }
    }
}

@Composable
private fun Chip(name: String, chosen: Boolean, onPick: () -> Unit) {
    val paint = buttonPaint()
    Box(
        Modifier.heightIn(min = 48.dp).clip(CircleShape).background(paint.fill).inkEdge(CircleShape, chosen = chosen)
            .selectable(chosen, role = Role.Tab, onClick = onPick).padding(horizontal = 16.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(name, style = OpenCodeTextStyles.subheadline, fontWeight = FontWeight.SemiBold, color = paint.letters)
    }
}

@Composable
private fun Note(words: String) = Text(
    words, style = OpenCodeTextStyles.body, color = OpenCodeTheme.colors.secondaryText, textAlign = TextAlign.Center,
    modifier = Modifier.fillMaxWidth().padding(32.dp),
)
