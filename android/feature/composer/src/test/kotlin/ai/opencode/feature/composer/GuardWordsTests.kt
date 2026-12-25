package ai.opencode.feature.composer

import ai.opencode.server.model.GuardLevel
import ai.opencode.server.model.GuardAnswer
import ai.opencode.server.model.GuardScope
import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.server.model.OpenCodePermissionRequest
import ai.opencode.server.model.privateRead
import ai.opencode.server.model.question
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GuardWordsTests {
    private val json = Json { ignoreUnknownKeys = true }

    private fun request(guard: String): OpenCodePermissionRequest = json.decodeFromString(
        OpenCodePermissionRequest.serializer(),
        """{"id":"per_1","sessionID":"ses_1","action":"bash","resources":["rm -r summer"],"metadata":{"guard":$guard}}""",
    )

    @Test
    fun whoseModelReadsItIsSaidEvenWithNothingElseToAllow() {
        val only = request(
            """{"mode":"big","asked":1798000000000,"folder":"/home/a","always":[],"findings":[],
                "private":{"what":"keys","target":"/home/a/.env","model":"m-1","provider":"p-1"}}""",
        )
        // No findings, so the plain Allow panel asks; a yes there counts as told, so it has the words.
        assertNull(only.question)
        assertEquals("A key file will be read by m-1 through p-1.", GuardWords.privateRead(only.privateRead!!))
        assertNull(request(wholeFolder).privateRead)
    }

    @Test
    fun aComputerWithOnlySingleChatsTakesNoYesForGood() {
        assertEquals(YesReach.Always, YesReach(onlyChats = false, save = listOf("rm *")))
        assertEquals(YesReach.Always, YesReach(onlyChats = false, save = null))
        assertEquals(YesReach.Chat, YesReach(onlyChats = true, save = emptyList()))
        assertEquals("what it would keep reaches past this chat", YesReach.Once, YesReach(onlyChats = true, save = listOf("rm *")))
    }

    private val wholeFolder = """
        {"mode":"big","asked":1798000000000,"folder":"/home/a/holiday","command":"rm -r summer","always":["folder","everywhere"],
         "findings":[{"kind":"delete","say":"delete.folder","title":"delete a whole folder","target":"/home/a/holiday/summer","count":12,
                      "undo":"no","key":"k","allows":"delete in holiday","always":["folder","everywhere"]}]}
    """.trimIndent()

    private fun server(live: Boolean, level: String) = """
        {"mode":"big","asked":1,"folder":"/w","always":["server","unknown"],
         "findings":[{"kind":"server","say":"server","title":"go in","target":"shop","user":"root","level":"$level","live":$live,
                      "undo":"unknown","key":"k","allows":"ssh shop","always":["server"]}]}
    """.trimIndent()

    @Test
    fun saysWhatWhereAndThatItIsGone() {
        val question = requireNotNull(request(wholeFolder).question)
        assertEquals("Rho wants to delete the whole folder summer", GuardWords.title("Rho", question))
        assertEquals(
            listOf(
                GuardWords.Row("Where", "holiday/summer, on the computer. 12 files"),
                GuardWords.Row("Undo", "No. It does not go to the Recycle Bin", warns = true),
            ),
            GuardWords.rows(question, input = null),
        )
        assertEquals(listOf(GuardScope.Folder, GuardScope.Everywhere), question.scopes(GuardLevel.Look))
    }

    @Test
    fun anUnknownSentenceUsesTheComputersOwn() {
        val question = requireNotNull(request(wholeFolder.replace("delete.folder", "delete.moon")).question)
        assertEquals("Rho wants to delete a whole folder", GuardWords.title("Rho", question))
    }

    @Test
    fun anOrdinaryPermissionIsNoBigThing() {
        val plain = OpenCodePermissionRequest(id = "p", sessionID = "s", action = "bash", resources = emptyList())
        assertNull(plain.question)
        assertNull(request("""{"findings":[],"folder":"/w"}""").question)
    }

    @Test
    fun aLiveServerIsNeverChangedUnasked() {
        val live = requireNotNull(request(server(live = true, level = "change")).question)
        assertEquals(GuardLevel.Change, live.askedLevel)
        assertTrue(live.scopes(GuardLevel.Change).isEmpty())
        assertEquals(listOf(GuardScope.Server), live.scopes(GuardLevel.Look))
        assertEquals("Rho wants to go into shop, another computer, as an administrator", GuardWords.title("Rho", live))
        val quiet = requireNotNull(request(server(live = false, level = "change")).question)
        assertEquals(listOf(GuardScope.Server), quiet.scopes(GuardLevel.Change))
        assertEquals(listOf(GuardScope.Server), live.always)
    }

    @Test
    fun theLevelGoesAlongOnlyForAnotherComputer() {
        val folder = requireNotNull(request(wholeFolder).question)
        assertEquals(GuardAnswer(scope = GuardScope.Chat), GuardPick().answer(GuardScope.Chat, folder))
        val server = requireNotNull(request(server(live = false, level = "look")).question)
        assertEquals(GuardAnswer(level = GuardLevel.Change), GuardPick(level = GuardLevel.Change).answer(null, server))
    }

    @Test
    fun unknownKindsAndScopesDoNotBreakTheRequest() {
        val question = requireNotNull(request("""{"folder":"/w","always":["moon","folder"],"findings":[{"kind":"moon","say":"new.moon","title":"watch the moon","allows":"watch"}]}""").question)
        assertEquals("Rho wants to watch the moon", GuardWords.title("Rho", question))
        assertEquals(listOf(GuardScope.Folder), question.always)
        assertFalse(question.isAdding)
    }

    @Test
    fun connectorRowsReadTheWordsThatWillBeSent() {
        val question = requireNotNull(request("""{"folder":"/w","always":["connector"],"findings":[{"kind":"connector","say":"send.connector","title":"send","target":"Mail","allows":"send mail"}]}""").question)
        val input = OpenCodeJSONValue.Object(
            mapOf(
                "Recipients" to OpenCodeJSONValue.Array(listOf(OpenCodeJSONValue.Str("a@example.com"))),
                "subject" to OpenCodeJSONValue.Str("Hello"),
                "body" to OpenCodeJSONValue.Str("The words"),
            ),
        )
        assertEquals(
            listOf(
                GuardWords.Row("To", "a@example.com"),
                GuardWords.Row("About", "Hello"),
                GuardWords.Row("Says", "The words"),
                GuardWords.Row("With", "Mail"),
            ),
            GuardWords.rows(question, input),
        )
    }
}
