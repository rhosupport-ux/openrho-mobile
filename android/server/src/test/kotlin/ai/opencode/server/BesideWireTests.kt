// OpenRho origin: new file.
package ai.opencode.server

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.live.BesideRules
import ai.opencode.server.live.besideActs
import ai.opencode.server.live.besideNotes
import ai.opencode.server.live.requestMakeBeside
import ai.opencode.server.model.BesideAct
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** The side chat of a talk: what it may do, and what it is told. */
class BesideWireTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun objects(json: String): List<JsonObject> = Json.parseToJsonElement(json).jsonArray.map { it.jsonObject }
    private fun rules(own: String) = BesideRules.of(Json.parseToJsonElement(own).jsonArray)
        .map { rule -> listOf("action", "resource", "effect").joinToString(" ") { rule.jsonObject.getValue(it).jsonPrimitive.content } }

    @Test
    fun itOnlyLooksAndNothingThePersonClosedIsOpened() {
        assertEquals(listOf("* * deny", "tell_main_chat * allow", "stop_main_chat * allow"), rules("[]"))
        val own = rules(
            """[{"action":"*","resource":"*","effect":"allow"},{"action":"edit","resource":"*","effect":"allow"},
                {"action":"read","resource":"*.env","effect":"ask"},{"action":"shell","resource":"*","effect":"allow"}]""",
        )
        assertEquals("* * deny", own.first())
        assertTrue("read * allow" in own)
        assertTrue("what asks first is refused: nobody would see the question", own.indexOf("read *.env deny") > own.indexOf("read * allow"))
        assertTrue(own.none { it.startsWith("edit") || it.startsWith("shell") })
    }

    @Test
    fun theNotesAreReadFromTheChatItself() {
        val messages = objects(
            """[{"id":"m1","type":"user","text":"Old one"},{"id":"m2","type":"assistant","content":[{"type":"text","text":"Old answer"}]},
                {"id":"m3","type":"user","text":"Voice delegation. Header.\n{\"instruction\":\"Change the prices\"}"},
                {"id":"m4","type":"assistant","content":[
                  {"type":"tool","name":"edit","state":{"status":"completed","input":{"filePath":"shop/prices.ts"}}},
                  {"type":"tool","name":"shell","state":{"status":"completed","input":{"command":"bun test","description":"Run the tests"}}},
                  {"type":"tool","name":"shell","state":{"status":"running","input":{"command":"bun run build"}}},
                  {"type":"text","text":"Prices are changed."}]}]""",
        )
        val notes = besideNotes(messages, since = "m2", waiting = listOf("Then the logo"))
        fun word(key: String) = notes[key]?.jsonPrimitive?.content
        fun list(key: String) = notes[key]?.jsonArray?.map { it.jsonPrimitive.content }
        assertEquals("Change the prices", word("asked"))
        assertEquals("Prices are changed.", word("said"))
        assertEquals(listOf("shop/prices.ts"), list("changed"))
        assertEquals(listOf("Run the tests"), list("ran"))
        assertEquals("shell bun run build", word("now"))
        assertEquals(listOf("Then the logo"), list("waiting"))
        assertEquals("what the side chat has already is not told again", null, notes["before"])
    }

    @Test
    fun itsTwoToolsAreReadFromTheirOwnResults() {
        val messages = objects(
            """[{"id":"m1","type":"assistant","content":[
                {"type":"tool","name":"tell_main_chat","state":{"status":"completed","metadata":{"beside":"told","words":"Use blue."}}},
                {"type":"tool","name":"stop_main_chat","state":{"status":"completed","metadata":{"beside":"stopped"}}},
                {"type":"tool","name":"read","state":{"status":"completed","metadata":{}}}]}]""",
        )
        assertEquals(listOf(BesideAct.Told("Use blue."), BesideAct.Stopped), besideActs(messages))
    }

    private val chat = """{"data":{"id":"ses_side","title":"Shop page","projectID":"p","location":{"directory":"/w/shop"},"time":{"created":1,"updated":1}}}"""

    private fun engine(refuse: String? = null) = WireFixture { request ->
        when {
            request.route == refuse -> Reply.Json(400, """{"name":"BadRequest","data":{"message":"no"}}""")
            request.path.endsWith("/message") -> Reply.Json(200, """{"data":[{"id":"m9","type":"user","text":"Hello"}]}""")
            request.path == "/api/agent" -> Reply.Json(200, """{"data":[{"id":"build","permissions":[{"action":"*","resource":"*","effect":"allow"}]}]}""")
            request.path.startsWith("/api/session") -> Reply.Json(200, chat)
            else -> Reply.Json(200, """{"data":[]}""")
        }
    }

    @Test
    fun itsRulesStandBeforeAnythingIsAsked() = runTest {
        engine().use { wire ->
            val side = requestMakeBeside(wire.server, "ses_main", named = "How far are you?")
            assertEquals("ses_side", side.session.id)
            assertEquals("m9", side.since)
            val own = wire.requests.single { it.method == "PATCH" }
            assertEquals("/api/session/ses_side", own.path)
            assertEquals("How far are you?", own.json().getValue("title").jsonPrimitive.content)
            assertEquals("ses_main", own.json().getValue("metadata").jsonObject.getValue("openrho/beside").jsonObject.getValue("sessionID").jsonPrimitive.content)
            assertEquals("deny", own.json().getValue("permissions").jsonArray.first().jsonObject.getValue("effect").jsonPrimitive.content)
            assertTrue(wire.requests.any { it.method == "PUT" && it.path == "/api/experimental/session/ses_side/instructions/entries/openrho.call.side" })
        }
    }

    @Test
    fun aCopyThatDidNotGetItsRulesGoesAgain() = runTest {
        engine(refuse = "PATCH /api/session/ses_side").use { wire ->
            val failure = runCatching { requestMakeBeside(wire.server, "ses_main", named = "How far?") }
            assertTrue(failure.isFailure)
            assertEquals("/api/session/ses_side", wire.requests.last { it.method == "DELETE" }.path)
        }
    }
}
