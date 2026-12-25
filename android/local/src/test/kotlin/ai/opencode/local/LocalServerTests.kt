package ai.opencode.local

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.engine.NoAnswer
import ai.opencode.engine.PhoneChatEvent
import ai.opencode.engine.PhoneMessage
import ai.opencode.engine.PhoneTool
import ai.opencode.engine.ToolAnswer
import ai.opencode.engine.ToolQuestion
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeServerEvent
import ai.opencode.server.OpenCodeLiveContentEvent
import ai.opencode.server.model.OpenCodeDirectoryListing
import ai.opencode.server.model.OpenCodeModelCatalog
import ai.opencode.server.model.OpenCodePermissionReply
import ai.opencode.server.model.OpenCodeTranscriptItem
import java.util.Collections
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** The phone answering as a server: what is written down, what a stop leaves behind, and who is asked. */
class LocalServerTests {
    @get:Rule val isolation = TestIsolationRule()

    @get:Rule val temporary = TemporaryFolder()

    /** What the app was asked to start a chat with, each time it was asked. */
    private class Starts {
        val histories: MutableList<List<PhoneMessage>> = Collections.synchronizedList(ArrayList())
        val always: MutableList<Set<String>> = Collections.synchronizedList(ArrayList())
    }

    private fun server(starts: Starts = Starts(), talk: (String, suspend (ToolQuestion) -> ToolAnswer) -> Flow<PhoneChatEvent>) =
        LocalServer(temporary.root) { _, history, always, ask ->
            starts.histories += history
            starts.always += always
            return@LocalServer { text -> talk(text, ask) }
        }

    private fun text(all: String) = PhoneChatEvent.Text(all)

    /** Says [event] and never ends by itself. */
    private fun hangs(event: PhoneChatEvent) = flow {
        emit(event)
        awaitCancellation()
    }

    /** Waits for the first event [found] accepts. The events begin before [act] runs, so none is missed. */
    private suspend fun after(server: LocalServer, act: suspend () -> Unit, found: (OpenCodeServerEvent) -> Boolean) = withTimeout(10.seconds) {
        val connected = CompletableDeferred<Unit>()
        val seen = launch { server.events().onEach { if (it == OpenCodeServerEvent.Connected) connected.complete(Unit) }.first(found) }
        connected.await()
        act()
        seen.join()
    }

    private val ended = { event: OpenCodeServerEvent -> event is OpenCodeServerEvent.ExecutionEnded }

    private inline fun <reified T : OpenCodeLiveContentEvent> shows() =
        { event: OpenCodeServerEvent -> event is OpenCodeServerEvent.ContentBatch && event.events.any { it is T } }

    private fun words(items: List<OpenCodeTranscriptItem>) = items.map {
        when (it) {
            is OpenCodeTranscriptItem.UserText -> "person: ${it.text}"
            is OpenCodeTranscriptItem.AssistantMarkdown -> "answer ${it.id.substringAfterLast('-')}"
            is OpenCodeTranscriptItem.Tool -> "${it.call.name} ${it.call.status.rawValue}"
            is OpenCodeTranscriptItem.Notice -> "notice: ${it.text}"
            else -> "other"
        }
    }

    private suspend fun refuses(act: suspend () -> Unit): OpenCodeClientError {
        try {
            act()
        } catch (error: OpenCodeClientError) {
            return error
        }
        fail("Nothing was refused")
        throw AssertionError()
    }

    @Test
    fun anAnswerWithAToolIsWrittenInItsOrder() = runBlocking {
        val phone = server { _, _ ->
            flowOf(
                text("Let me look."), PhoneChatEvent.ToolStarted("search", """{"q":"zoo"}"""),
                PhoneChatEvent.ToolFinished("search", "Closed on Monday"), text("Let me look.On Monday."),
            )
        }
        phone.create("one")
        after(phone, { phone.send("When is the zoo closed?", "m1", "one") }, ended)
        assertEquals(listOf("person: When is the zoo closed?", "answer 0", "search completed", "answer 1"), words(phone.transcript("one", 10)))
        assertEquals("Let me look.\n\nOn Monday.", phone.reply("m1", "one"))
        assertFalse(phone.isRunning("one"))
        assertEquals("When is the zoo closed?", phone.session("one").title)
    }

    @Test
    fun theSameMessageTwiceIsAnsweredOnce() = runBlocking {
        val phone = server { said, _ -> flowOf(text(said)) }
        phone.create("one")
        after(phone, { phone.send("Hi", "m1", "one") }, ended)
        phone.send("Hi", "m1", "one")
        assertEquals(2, phone.transcript("one", 10).size)
    }

    @Test
    fun aChatGoesOnAfterTheAppWasClosed() = runBlocking {
        val first = server { _, _ -> flowOf(PhoneChatEvent.ToolStarted("list_mail", "{}"), PhoneChatEvent.ToolFinished("list_mail", "One mail"), text("One mail came in.")) }
        first.create("one/../two")
        after(first, { first.send("Any mail?", "m1", "one/../two") }, ended)

        val starts = Starts()
        val second = server(starts) { _, _ -> flowOf(text("From the bank.")) }
        after(second, { second.send("From whom?", "m2", "one/../two") }, ended)
        assertEquals(
            listOf(listOf(PhoneMessage.Person("Any mail?"), PhoneMessage.Tool("list_mail", "{}", "One mail"), PhoneMessage.Model("One mail came in."))),
            starts.histories,
        )
        second.delete("one/../two")
        assertEquals(emptyList<String>(), temporary.root.list().orEmpty().toList())
    }

    @Test
    fun aStopKeepsTheWordsSoFarAndTheNextMessageStartsFromThem() = runBlocking {
        val starts = Starts()
        val phone = server(starts) { said, _ -> if (said == "Tell me a story") hangs(text("Once upon")) else flowOf(text("Sure.")) }
        phone.create("one")
        after(phone, { phone.send("Tell me a story", "m1", "one") }, shows<OpenCodeLiveContentEvent.TextDelta>())
        after(phone, { assertTrue(phone.stop("one")) }, ended)
        assertEquals("Once upon", phone.reply("m1", "one"))
        after(phone, { phone.send("Shorter", "m2", "one") }, ended)
        assertEquals(listOf(PhoneMessage.Person("Tell me a story"), PhoneMessage.Model("Once upon")), starts.histories.last())
    }

    @Test
    fun aToolCutShortIsShownAsStopped() = runBlocking {
        val phone = server { _, _ -> hangs(PhoneChatEvent.ToolStarted("search", "{}")) }
        phone.create("one")
        after(phone, { phone.send("Look it up", "m1", "one") }, shows<OpenCodeLiveContentEvent.ToolCalled>())
        after(phone, { assertTrue(phone.stop("one")) }, ended)
        assertEquals(listOf("person: Look it up", "search error"), words(phone.transcript("one", 10)))
    }

    @Test
    fun aToolWaitsForThePersonAndAlwaysIsKeptWithTheChat() = runBlocking {
        val phone = server { _, ask -> flow { emit(text(ask(ToolQuestion("search", PhoneTool.Effect.Reads, """{"q":"zoo"}""", false)).name)) } }
        phone.create("one")
        after(phone, { phone.send("Search", "m1", "one") }) { it == OpenCodeServerEvent.AttentionChanged("one") }
        val question = phone.openQuestions(listOf("one")).single()
        assertEquals("search", question.action)
        assertTrue(phone.openQuestions(listOf("another")).isEmpty())
        after(phone, { phone.answer(question.id, OpenCodePermissionReply.Always) }, ended)
        assertEquals("Always", phone.reply("m1", "one"))
        assertTrue(refuses { phone.answer(question.id, OpenCodePermissionReply.Once) }.requestSettled)

        val starts = Starts()
        val reopened = server(starts) { _, _ -> flowOf(text("Yes")) }
        after(reopened, { reopened.send("Again", "m2", "one") }, ended)
        assertEquals(listOf(setOf("search")), starts.always)
        reopened.toolsChanged()
        assertTrue(reopened.whole("one").always.isEmpty())
    }

    @Test
    fun aStopWhileAToolWaitsTakesTheQuestionAway() = runBlocking {
        val phone = server { _, ask -> flow { emit(text(ask(ToolQuestion("search", PhoneTool.Effect.Reads, "{}", false)).name)) } }
        phone.create("one")
        after(phone, { phone.send("Search", "m1", "one") }) { it == OpenCodeServerEvent.AttentionChanged("one") }
        after(phone, { phone.stop("one") }, ended)
        assertTrue(phone.openQuestions(listOf("one")).isEmpty())
        assertFalse(phone.isRunning("one"))
    }

    @Test
    fun aModelThatFailsSaysSoInTheChat() = runBlocking {
        val phone = server { _, _ -> flow { throw NoAnswer() } }
        phone.create("one")
        after(phone, { phone.send("Hi", "m1", "one") }, ended)
        assertTrue(words(phone.transcript("one", 10)).last().startsWith("notice: The model stopped before it answered"))
    }

    @Test
    fun oneAnswerAtATimeAndLeavingTheAppSaysWhyItStopped() = runBlocking {
        val phone = server { _, _ -> hangs(text("Once upon")) }
        phone.create("one")
        phone.create("two")
        after(phone, { phone.send("Tell me a story", "m1", "one") }, shows<OpenCodeLiveContentEvent.TextDelta>())
        refuses { phone.send("Hi", "m2", "two") }
        assertTrue(phone.transcript("two", 10).isEmpty())
        after(phone, { phone.leftTheScreen() }, ended)
        val said = words(phone.transcript("one", 10))
        assertEquals(3, said.size)
        assertTrue(said.last().startsWith("notice: The answer stopped when you left the app"))
    }

    @Test
    fun theAppsOwnReasonIsShownWhenNoModelCanAnswer() = runBlocking {
        val phone = LocalServer(temporary.root) { _, _, _, _ -> throw OpenCodeClientError("There is no model on this phone.") }
        phone.create("one")
        after(phone, { phone.send("Hi", "m1", "one") }, ended)
        assertEquals(listOf("person: Hi", "notice: There is no model on this phone."), words(phone.transcript("one", 10)))
    }

    /** The phone answers only for its own row; every other server is asked over the network, by the call that was meant. */
    @Test
    fun anotherServerIsNeverAnsweredByThePhone() = runBlocking {
        val network = OpenCodeClient.testValue.copy(
            health = { throw OpenCodeClientError("network") },
            mentionSessions = { _, _, _ -> throw OpenCodeClientError("mentions") },
            events = { emptyFlow() },
        )
        val client = network.answering(server { _, _ -> flowOf(text("Yes")) }) { OpenCodeModelCatalog(emptyList(), null) }
        val computer = OpenCodeServer(url = "http://one.test", username = "opencode", password = "")
        client.health(thisPhoneServer())
        assertEquals("network", refuses { client.health(computer) }.message)
        assertEquals("mentions", refuses { client.mentionSessions(computer, "", 5) }.message)
        assertTrue(client.mentionSessions(thisPhoneServer(), "", 5).isEmpty())
        assertEquals(OpenCodeServerEvent.Connected, client.events(thisPhoneServer()).first())
    }

    /** The form was tried on a real OpenRho with the iPhone's copy (24 December 2026): it took the chat and its model went on from it. */
    @Test
    fun aChatForAComputerHasEverythingSaidAndIdentifiersOfItsOwn() = runBlocking {
        val phone = server { _, _ ->
            flowOf(PhoneChatEvent.ToolStarted("search", """{"q":"zoo"}"""), PhoneChatEvent.ToolFinished("search", "Closed on Monday"), text("On Monday."))
        }
        phone.create("one")
        after(phone, { phone.send("When is the zoo closed?", "m1", "one") }, ended)
        phone.note("one", "Couldn’t hand this chat over.")
        val body = HandOverCopy(phone.whole("one"), "/work").body
        val messages = body.getValue("messages").jsonArray.map { it.jsonObject }
        assertEquals("""{"directory":"/work"}""", body["location"].toString())
        assertEquals(2, messages.size) // The app's own note stays on the phone.
        assertEquals("When is the zoo closed?", messages[0].getValue("text").jsonPrimitive.content)
        assertFalse(messages[0].getValue("id").jsonPrimitive.content == "m1")
        val content = messages[1].getValue("content").jsonArray
        assertEquals(2, content.size)
        assertEquals("""{"q":"zoo"}""", content[0].jsonObject.getValue("state").jsonObject["input"].toString())
        assertEquals("""{"type":"text","text":"On Monday."}""", content[1].toString())
    }

    @Test
    fun aComputerThatCantTakeTheChatIsNamedInIt() = runBlocking {
        val phone = server { _, _ -> flowOf(text("Yes")) }
        phone.create("one")
        val computer = OpenCodeServer(url = "http://one.test", username = "opencode", password = "", name = "Studio")
        val network = OpenCodeClient.testValue.copy(listDirectory = { _, _ -> OpenCodeDirectoryListing("/work", emptyList()) })
        assertNull(HandOver.run("one", computer, phone, network) { _, _ -> throw OpenCodeClientError("Not found", statusCode = 404) })
        assertEquals("notice: Studio can’t take over a chat yet. Update OpenRho there.", words(phone.transcript("one", 10)).last())
        assertTrue(HandOver.run("one", computer, phone, network) { _, _ -> }!!.startsWith("ses_"))
    }
}
