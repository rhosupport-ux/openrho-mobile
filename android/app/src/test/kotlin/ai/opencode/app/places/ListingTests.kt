package ai.opencode.app.places

import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Test

class ListingTests {
    private val now = Instant.parse("2026-12-26T18:00:00Z")

    private fun row(id: String, code: Boolean = false, needsYou: Boolean = false, working: Boolean = false, unread: Boolean = false, pinned: Boolean = false, hoursAgo: Long = 1, directory: String = "/site") =
        ChatRow(id, id, null, "site", directory, now.minusSeconds(hoursAgo * 3600), code, needsYou, working, unread, pinned)

    @Test
    fun `what asks you waits before what finished unread, and only two`() {
        val listing = Listing(listOf(row("read"), row("finished", unread = true), row("asks", needsYou = true), row("also", unread = true)))
        assertEquals(listOf("asks", "finished"), listing.waiting().map { it.id })
        assertEquals(emptyList<ChatRow>(), Listing(listOf(row("read"), row("works", working = true))).waiting())
    }

    @Test
    fun `each place lists its own side, and a computer with one list shows it in both`() {
        val both = Listing(listOf(row("a"), row("b", code = true), row("c", code = true, directory = "/roof")), hasChatSide = true)
        assertEquals(listOf("a"), both.side(code = false).map { it.id })
        assertEquals(listOf("b", "c"), both.side(code = true).map { it.id })
        assertEquals(listOf("c"), both.side(code = true, project = "/roof").map { it.id })
        val one = Listing(listOf(row("b", code = true)), hasChatSide = false)
        assertEquals(listOf("b"), one.side(code = false).map { it.id })
    }

    @Test
    fun `code sorts by what asks, what works, then the rest`() {
        val rows = listOf(row("done"), row("works", working = true), row("asks", needsYou = true))
        assertEquals(listOf(Section.NeedsYou, Section.Working, Section.Done), byState(rows, Section.Done).map { it.first })
        assertEquals(listOf(Section.NeedsYou, Section.Working), byState(rows, null).map { it.first })
    }

    @Test
    fun `chat sorts by pinned and day`() {
        val rows = listOf(row("today"), row("old", hoursAgo = 80), row("yesterday", hoursAgo = 24), row("pinned", pinned = true, hoursAgo = 90))
        assertEquals(
            listOf(Section.Pinned to "pinned", Section.Today to "today", Section.Yesterday to "yesterday", Section.Earlier to "old"),
            byDay(rows, now, ZoneOffset.UTC).map { it.first to it.second.single().id },
        )
    }
}
