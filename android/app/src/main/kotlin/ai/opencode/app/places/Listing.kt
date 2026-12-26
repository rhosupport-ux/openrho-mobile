package ai.opencode.app.places

import ai.opencode.feature.drawer.HomeFeature
import ai.opencode.feature.drawer.agentState
import ai.opencode.feature.drawer.hiddenSessionIDs
import ai.opencode.feature.drawer.isPinned
import ai.opencode.feature.drawer.isUnread
import ai.opencode.feature.drawer.sideOfSession
import ai.opencode.feature.drawer.statusSnapshot
import ai.opencode.server.chat.ChatSide
import java.time.Instant
import java.time.ZoneId

/** One chat, as the places list it. */
data class ChatRow(
    val id: String,
    val title: String,
    val words: String?,
    val project: String?,
    val directory: String,
    val updated: Instant,
    val code: Boolean,
    val needsYou: Boolean,
    val working: Boolean,
    val unread: Boolean,
    val pinned: Boolean,
)

/** What the places know of the computer's chats. */
data class Listing(
    val rows: List<ChatRow> = emptyList(),
    val computer: String = "",
    val connected: Boolean = false,
    /** Folder and name, of the folders that hold a Code chat. */
    val projects: List<Pair<String, String>> = emptyList(),
    /** A computer without the chat agent has one list, and both places show it. */
    val hasChatSide: Boolean = false,
    val hasCodeSide: Boolean = true,
)

/** Every root chat the drawer would list, on both sides, newest first. */
fun HomeFeature.State.listing(): Listing {
    val hidden = hiddenSessionIDs
    val status = statusSnapshot()
    val names = projects.associate { it.id to it.name }
    val folders = projects.associate { it.id to it.directory }
    val rows = sessions.filter { it.parentID == null && !it.isArchived && it.id !in hidden }
        .sortedByDescending { it.updatedAt }
        .map { session ->
            val needsYou = status.showsActivity && session.id in status.attention
            val working = !needsYou && status.showsActivity && session.id in status.busy
            ChatRow(
                id = session.id,
                title = session.title,
                words = agentState(session, status)?.words(),
                project = names[session.projectID],
                directory = folders[session.projectID] ?: session.directory,
                updated = session.updatedAt,
                code = sideOfSession(session) == ChatSide.Code,
                needsYou = needsYou,
                working = working,
                unread = !working && isUnread(session),
                pinned = isPinned(session.id),
            )
        }
    return Listing(
        rows = rows,
        computer = server.displayName,
        connected = isConnected,
        projects = rows.filter { it.code && it.project != null }.map { it.directory to it.project.orEmpty() }.distinctBy { it.first },
        hasChatSide = rows.any { !it.code },
    )
}

/** The rows of the Chat place, or of the Code place in one [project]; a computer with one list shows it in both. */
fun Listing.side(code: Boolean, project: String? = null): List<ChatRow> {
    val mine = if (hasChatSide) rows.filter { it.code == code } else rows
    return if (code && project != null) mine.filter { it.directory == project } else mine
}

/** At most [most] real things that wait: what asks you first, then what finished unread. */
fun Listing.waiting(most: Int = 2): List<ChatRow> =
    (rows.filter { it.needsYou } + rows.filter { !it.needsYou && it.unread }).take(most)

enum class Section { NeedsYou, Working, New, Done, Pinned, Today, Yesterday, Earlier }

/** Code and Rho: what asks you, what works, then the rest under [rest]; null leaves the rest out. */
fun byState(rows: List<ChatRow>, rest: Section?): List<Pair<Section, List<ChatRow>>> {
    val asks = rows.filter { it.needsYou }
    val works = rows.filter { it.working }
    val other = rows.filter { !it.needsYou && !it.working }
    return listOfNotNull(
        (Section.NeedsYou to asks).takeIf { asks.isNotEmpty() },
        (Section.Working to works).takeIf { works.isNotEmpty() },
        rest?.takeIf { other.isNotEmpty() }?.let { it to other },
    )
}

/** Chat: pinned, then by day. */
fun byDay(rows: List<ChatRow>, now: Instant, zone: ZoneId): List<Pair<Section, List<ChatRow>>> {
    val today = now.atZone(zone).toLocalDate()
    return rows.groupBy {
        val day = it.updated.atZone(zone).toLocalDate()
        when {
            it.pinned -> Section.Pinned
            !day.isBefore(today) -> Section.Today
            day == today.minusDays(1) -> Section.Yesterday
            else -> Section.Earlier
        }
    }.toList().sortedBy { it.first.ordinal }
}
