// OpenRho origin: new test file for the thumbs under an answer.
package ai.opencode.server.rhobear

import ai.opencode.core.sharing.AnswerVote
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/** What the thumbs send to RHOBEAR (rhobear-builds cloud/src/inference/model-feedback.mjs). */
class AnswerNoteTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test
    fun aThumbAndANoteGoWithTheAccountAndNothingElse() = runTest {
        val fixture = WireFixture { Reply.Json(200, """{"thumb":"up"}""") }
        try {
            val cloud = RhobearAccountClient(baseURL = fixture.url)
            val account = RhobearAccount("session")
            cloud.vote(account, "glm-5.3", AnswerVote.Up)
            cloud.vote(account, "glm-5.3", null)
            cloud.note(account, "glm-5.3", "Wrong city.")
            assertEquals(setOf("POST /v1/models/feedback"), fixture.requests.map { it.route }.toSet())
            assertEquals(setOf("Bearer session"), fixture.requests.map { it.header("Authorization") }.toSet())
            assertEquals(
                listOf(
                    """{"model":"glm-5.3","thumb":"up"}""",
                    """{"model":"glm-5.3","thumb":null}""",
                    """{"model":"glm-5.3","kind":"feedback","text":"Wrong city."}""",
                ),
                fixture.requests.map { it.json().toString() },
            )
        } finally { fixture.close() }
    }

    @Test
    fun theAnswerIsInTheNoteOnlyWhenItIsGiven() {
        assertEquals("", AnswerNote.text("  "))
        assertEquals("Wrong city.", AnswerNote.text(" Wrong city.\n"))
        assertEquals("Wrong city.\n\nThe answer:\nParis", AnswerNote.text("Wrong city.", "Paris"))
        assertEquals("The answer:\nParis", AnswerNote.text("", "Paris"))
    }
}
