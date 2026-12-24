package ai.opencode.server

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.model.GuardAnswer
import ai.opencode.server.model.GuardLevel
import ai.opencode.server.model.GuardMode
import ai.opencode.server.model.GuardScope
import ai.opencode.server.model.OpenCodePermissionReply
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test

class OpenCodeClientGuardTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun json(text: String): JsonElement = Json.parseToJsonElement(text)

    @Test
    fun guardCallsUseThePhoneContract() = runTest {
        withFixture(WireFixture { request ->
            when (request.route) {
                "GET /api/session/ses_1/guard" -> Reply.Json(200, """{"now":{"mode":"big","until":null},"from":"chat","chosen":true}""")
                "GET /api/guard" -> Reply.Json(200, """{"state":{"now":{"mode":"ask"},"from":"everything","chosen":false},"servers":{}}""")
                "GET /api/guard/grant" -> Reply.Json(200, """{"data":[{"id":"gr_1","scope":"folder","allows":"read files","kind":"delete","created":1}]}""")
                else -> Reply.status(204)
            }
        }) { fixture ->
            val client = OpenCodeClient.liveValue
            assertEquals(GuardMode.Big, client.guardState(fixture.server, "ses_1")?.now?.mode)
            assertEquals("everything", client.guardEverywhere(fixture.server)?.from)
            client.allowGuarded(fixture.server, "ses_1", "per_1", OpenCodePermissionReply.Always, GuardAnswer(scope = GuardScope.Folder))
            client.setGuardMode(fixture.server, "ses_1", GuardMode.Ask)
            assertEquals("gr_1", client.guardGrants(fixture.server).single().id)
            client.removeGuardGrant(fixture.server, "gr_1")

            assertEquals(
                listOf(
                    "GET /api/session/ses_1/guard",
                    "GET /api/guard",
                    "POST /api/session/ses_1/permission/per_1/reply",
                    "PUT /api/session/ses_1/guard",
                    "GET /api/guard/grant",
                    "DELETE /api/guard/grant/gr_1",
                ),
                fixture.requests.map { it.route },
            )
            assertEquals(json("""{"decision":"always","scope":"folder"}"""), fixture.requests[2].json())
            assertEquals(json("""{"choice":{"mode":"ask"}}"""), fixture.requests[3].json())
        }
    }

    @Test
    fun guardedReplySendsTheLevelOnlyWhenPicked() = runTest {
        withFixture(WireFixture { Reply.status(204) }) { fixture ->
            OpenCodeClient.liveValue.allowGuarded(
                fixture.server,
                "ses_1",
                "per_1",
                OpenCodePermissionReply.Always,
                GuardAnswer(scope = GuardScope.Server, level = GuardLevel.Change),
            )
            assertEquals(json("""{"decision":"always","scope":"server","level":"change"}"""), fixture.requests.single().json())
        }
    }

    @Test
    fun guardReadsReturnNullForAnOlderComputer() = runTest {
        withFixture(WireFixture { Reply.status(404) }) { fixture ->
            val client = OpenCodeClient.liveValue
            assertNull(client.guardState(fixture.server, "ses_1"))
            assertNull(client.guardEverywhere(fixture.server))
            assertEquals(listOf("GET /api/session/ses_1/guard", "GET /api/guard"), fixture.requests.map { it.route })
        }
    }

    @Test
    fun anOlderComputerFromAwayRefusesAndCountsAsOlder() = runTest {
        withFixture(WireFixture { Reply.Json(403, """{"error":"machine_scope"}""") }) { fixture ->
            assertNull(OpenCodeClient.liveValue.guardEverywhere(fixture.server))
            assertNull(OpenCodeClient.liveValue.guardState(fixture.server, "ses_1"))
        }
    }

    private suspend fun <T> withFixture(fixture: WireFixture, block: suspend (WireFixture) -> T): T =
        try { block(fixture) } finally { fixture.close() }
}
