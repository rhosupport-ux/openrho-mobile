// OpenRho origin: new test file for Report This Reply.
package ai.opencode.server.rhobear

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** What a reported reply sends to RHOBEAR's safety channel (rhobear-builds cloud/src/safety/reports.mjs). */
class ReplyReportTests {
    @get:Rule val isolation = TestIsolationRule()

    private val report = ReplyReport(ReplyReport.Reason.Hate, reply = "A rude reply.", model = "GLM 5.3 Flash", note = " It insulted me. ")

    @Test
    fun aReportNeedsNoAccountAndSaysOnlyWhatThePersonSaw() = runTest {
        val fixture = WireFixture { Reply.Json(201, """{"reference":"RB-20261223-ABCDEFGH","acknowledged":false}""") }
        try {
            assertEquals("RB-20261223-ABCDEFGH", RhobearAccountClient(baseURL = fixture.url).report(report))
            val request = fixture.requests.single()
            assertEquals("POST /v1/safety/reports", request.route)
            assertNull(request.header("Authorization"))
            val body = request.json().mapValues { it.value.jsonPrimitive.content }
            assertEquals(setOf("category", "target", "description", "good_faith", "accurate"), body.keys)
            assertEquals("other", body["category"])
            assertEquals("true", body["good_faith"])
            assertEquals("Reason: hate or harassment\nModel: GLM 5.3 Flash\nAdded by the person: It insulted me.\n\nThe reply:\nA rude reply.", body["description"])
        } finally { fixture.close() }
    }

    @Test
    fun aMinorIsUrgentAndEverythingElseIsNot() {
        assertEquals("ai_sexual_minor", ReplyReport.Reason.SexualMinor.category)
        assertEquals(setOf("other"), (ReplyReport.Reason.entries - ReplyReport.Reason.SexualMinor).map { it.category }.toSet())
    }

    @Test
    fun aLongReplyIsCutWhereThePersonCanSeeItAndFitsTheServersLimit() {
        val long = report.copy(reply = "🙂".repeat(9000), note = "n".repeat(ReplyReport.NOTE_LIMIT), model = "m".repeat(300))
        assertTrue(long.description.length <= 5000)
        assertTrue(long.sentReply.endsWith("[…]"))
        assertTrue(long.description.endsWith(long.sentReply))
        assertFalse("never half an emoji", long.sentReply.removeSuffix("\n[…]").last().isHighSurrogate())
        assertEquals("A rude reply.", report.sentReply)
    }

    @Test
    fun aFileInsideTheReplyNeverGoesAlong() {
        // The server refuses any text that carries a file inline (its FILE_PATTERN).
        val refused = Regex("""data:[^,\s]*;base64,|data:image/""", RegexOption.IGNORE_CASE)
        val picture = report.copy(reply = "See ![](DATA:image/png;base64,AAAA) and data:text/plain;base64,QQ==", note = "data:image/png", model = null)
        assertFalse(refused.containsMatchIn(picture.description))
        assertFalse(picture.description.contains("Model:"))
        assertEquals("See ![]([file left out]) and [file left out]", picture.sentReply)
        assertFalse("nor its contents", picture.description.contains("AAAA") || picture.description.contains("QQ=="))
        assertEquals("The data: it is fine", report.copy(reply = "The data: it is fine").sentReply)
    }
}
