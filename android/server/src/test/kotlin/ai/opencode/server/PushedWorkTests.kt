package ai.opencode.server

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.model.PushedSign
import ai.opencode.server.model.PushedWork
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** iOS `PushedWorkTests`. */
class PushedWorkTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun item(extra: String, id: String = "ses_1", at: Int = 1, base: String = "main") =
        """{"sessionID":"$id","agent":"Rho","repo":"shop","branch":"fix-login","base":"$base","folder":"/w/shop","at":$at,"files":4,"additions":120,"deletions":8,$extra}"""

    private suspend fun read(json: String): PushedWork? {
        var work: PushedWork? = null
        withFixture(WireFixture { Reply.Json(200, json) }) { work = OpenCodeClient.liveValue.pushedWork(it.server, "ses_1") }
        return work
    }

    @Test
    fun theFirstSignThatFits() = runTest {
        fun pull(state: String, checks: String = "null", review: String = "null") =
            """"pull":{"number":1,"title":"Fix","state":"$state","url":"https://github.com/x/1","checks":$checks,"review":$review}"""
        val cases = listOf(
            """"page":"https://github.com/x","pull":null,"live":null""" to PushedSign.Pushed,
            pull("open", review = "\"waiting\"") to PushedSign.Open,
            pull("open", """{"passed":3,"failed":0,"running":0}""", "\"approved\"") to PushedSign.Reviewed,
            pull("open", """{"passed":3,"failed":0,"running":1}""", "\"approved\"") to PushedSign.ChecksRunning,
            pull("open", """{"passed":3,"failed":1,"running":1}""") to PushedSign.ChecksFailed,
            pull("open", """{"passed":3,"failed":0,"running":1}""", "\"changes_requested\"") to PushedSign.NeedsWork,
            pull("open", """{"passed":0,"failed":1,"running":0}""", "null,\"conflict\":true") to PushedSign.Conflict,
            pull("draft", """{"passed":0,"failed":1,"running":0}""") to PushedSign.Draft,
            pull("closed") to PushedSign.Closed,
            pull("merged") to PushedSign.Merged,
            pull("merged") + ""","live":""""" to PushedSign.Live,
            pull("new-word") to PushedSign.Pushed,
        )
        for ((extra, sign) in cases) assertEquals(extra, sign, read("""{"access":"ready","items":[${item(extra)}]}""")?.items?.first()?.sign)
    }

    @Test
    fun newestFirstAndOneUnreadableItemHidesNothing() = runTest {
        val work = read(
            """{"access":"later-word","items":[{"odd":1},${item(""""pull":null""")},${item(""""pull":null,"live":"http://plain.example"""", id = "ses_2", at = 2)}]}""",
        )!!
        assertEquals(PushedWork.Access.NotAsked, work.access)
        assertEquals(listOf("ses_2", "ses_1"), work.items.map { it.sessionID })
        assertNull(work.items.first().site)
        assertEquals(mapOf("ses_1" to PushedSign.Pushed, "ses_2" to PushedSign.Live), work.signs)
    }

    @Test
    fun straightToTheMainBranchAsksForNothing() = runTest {
        assertFalse(read("""{"access":"ready","items":[${item(""""pull":null""")}]}""")!!.items.first().isStraight)
        assertTrue(read("""{"access":"ready","items":[${item(""""pull":null""", base = "fix-login")}]}""")!!.items.first().isStraight)
    }

    @Test
    fun aComputerWithoutTheListHasNone() = runTest {
        withFixture(WireFixture { Reply.status(404) }) { assertNull(OpenCodeClient.liveValue.pushedWork(it.server, null)) }
    }

    private suspend fun <T> withFixture(fixture: WireFixture, block: suspend (WireFixture) -> T): T =
        try { block(fixture) } finally { fixture.close() }
}
