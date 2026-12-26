// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.feature.voice.VoiceFeatureTestSupport.receive
import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.ImmediateClock
import ai.opencode.feature.voice.VoiceFeatureTestSupport.LockIsolated
import ai.opencode.feature.voice.VoiceFeatureTestSupport.append
import ai.opencode.feature.voice.VoiceFeatureTestSupport.copy
import ai.opencode.feature.voice.VoiceFeatureTestSupport.server
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceCall
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceTest
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.model.OpenCodeModelCatalog
import java.time.Instant
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Rho's words for the chats, over the same tools the other voices' delegator uses. */
class RhoOmniChatsTests {
    private val asked = mutableListOf<String>()

    private fun words(vararg pairs: Pair<String, String>) = JsonObject(pairs.associate { it.first to JsonPrimitive(it.second) })

    private fun ask(name: String, arguments: JsonObject = JsonObject(emptyMap()), vararg answers: Pair<String, String>): String = runBlocking {
        RhoOmniChats.run(name, arguments, "/front") { tool, given ->
            asked += "$tool $given"
            answers.toMap().getValue(tool)
        }
    }

    private fun refused(block: () -> Unit): String = try {
        block()
        fail("Expected a reason")
        ""
    } catch (error: OpenCodeClientError) {
        error.message
    }

    private fun askFirst(name: String, arguments: JsonObject, vararg answers: Pair<String, String>): RhoOmniAsk? = runBlocking {
        RhoOmniChats.askFirst("call", name, arguments, "/home/me/front") { tool, _ -> answers.toMap().getValue(tool) }
    }

    @Test fun nothingIsSentStartedOrStoppedBeforeTheChatAndTheWordsAreShown() {
        val read = "read_session" to """{"title":"Roof","messages":[]}"""
        val send = askFirst("chats.send", words("chat" to "a", "message" to "Order the tiles"), read)!!
        assertEquals("Roof" to "Order the tiles", send.place to send.message)
        val stop = askFirst("chats.stop", words("chat" to "a"), read)!!
        assertEquals("Roof" to null, stop.place to stop.message)
        val start = askFirst("chats.start", words("folder" to "house", "message" to "Check the gutter"), "list_projects" to """[{"name":"house","directory":"/home/me/house"}]""")!!
        assertEquals("house" to "Check the gutter", start.place to start.message)
        // The yes is for what was shown: the folder is settled before it is asked.
        assertEquals("/home/me/house", start.arguments["folder"]?.stringValue)
    }

    @Test fun whatChangesNothingAsksNothing() {
        for (name in listOf("chats.list", "chats.read", "chats.open")) assertEquals(null, askFirst(name, words("chat" to "a")))
        assertEquals(null, askFirst("chats.start", words()))
        assertEquals("There is no such chat.", refused { askFirst("chats.stop", words("chat" to "z"), "read_session" to """{"error":"There is no such chat."}""") })
    }

    @Test fun aChatSaysWhetherItWorksWaitsOrAsks() {
        val rows = """[
            {"id":"a","title":"Roof","project":"house","working":true,"needs_input":false,"on_screen":true,"unread":false},
            {"id":"b","title":"Invoice","project":"books","working":true,"needs_input":true,"on_screen":false,"unread":true},
            {"id":"c","title":"Old","project":"books","working":false,"needs_input":"unknown","on_screen":false,"unread":"unknown"}
        ]"""
        assertEquals(
            """[{"id":"a","title":"Roof","state":"working","folder":"house","on_screen":true},""" +
                """{"id":"b","title":"Invoice","state":"asks","folder":"books","unread":true},""" +
                """{"id":"c","title":"Old","state":"finished","folder":"books"}]""",
            ask("chats.list", answers = arrayOf("list_sessions" to rows)),
        )
        ask("chats.list", words("search" to "roof"), "search_sessions" to "[]")
        assertEquals(listOf("list_sessions {}", """search_sessions {"query":"roof"}"""), asked)
    }

    @Test fun aChatIsReadInTheOrderItWasWritten() {
        assertEquals(
            """[{"from":"you","text":"Compare: both quotes"},{"from":"agent","text":"The first is cheaper."}]""",
            ask("chats.read", words("chat" to "a"), "read_session" to """{"title":"Roof","messages":["user: Compare: both quotes","assistant: The first is cheaper."]}"""),
        )
        assertEquals(listOf("""read_session {"session_id":"a"}"""), asked)
    }

    @Test fun aLongAnswerLosesItsOldestMessagesNeverTheNewest() {
        val lines = (1..40).map { "assistant: $it " + "x".repeat(900) }
        val answer = ask("chats.read", words("chat" to "a"), "read_session" to JsonObject(mapOf("messages" to JsonArray(lines.map(::JsonPrimitive)))).toString())
        assertTrue(answer.encodeToByteArray().size <= RhoOmniChats.ANSWER_LIMIT)
        assertTrue(answer.contains("40 xxx"))
        assertTrue(!answer.contains("\"1 xxx"))
    }

    @Test fun aMessageThatWasNotTakenIsNeverCalledSent() {
        ask("chats.send", words("chat" to "a", "message" to "Use the cheaper quote."), "send_message" to """{"sent_to":"Roof"}""")
        assertEquals(listOf("""send_message {"session_id":"a","text":"Use the cheaper quote."}"""), asked)
        assertTrue(refused { ask("chats.send", words("chat" to "a", "message" to "Yes"), "send_message" to """{"not_sent":true,"note":"…"}""") }.startsWith("Not sent"))
        assertEquals("No such session.", refused { ask("chats.send", words("chat" to "z", "message" to "Yes"), "send_message" to """{"error":"No such session."}""") })
        refused { ask("chats.send", words("chat" to "a")) }
    }

    @Test fun aStopEndsTheWorkOfTheNamedChat() {
        assertTrue("chats.stop" in RhoOmniChats.methods)
        assertEquals("""{"interrupted":"Roof"}""", ask("chats.stop", words("chat" to "a"), "interrupt_session" to """{"interrupted":"Roof"}"""))
        assertEquals(listOf("""interrupt_session {"session_id":"a"}"""), asked)
        refused { ask("chats.stop") }
    }

    @Test fun aNewChatStartsInTheFolderThatWasSaidOrTheOneInFront() {
        val projects = "list_projects" to """[{"name":"books","directory":"/work/books"},{"name":"roof","directory":"/work/roof"},{"name":"roof","directory":"/old/roof"}]"""
        val made = "create_session" to """{"created":"new","project":"books"}"""
        assertEquals("""{"id":"new","title":"","folder":"books"}""", ask("chats.start", words("message" to "The invoice", "folder" to "Books"), projects, made))
        ask("chats.start", JsonObject(emptyMap()), made)
        assertEquals(
            listOf("list_projects {}", """create_session {"directory":"/work/books","text":"The invoice"}""", """create_session {"directory":"/front"}"""),
            asked,
        )
        val twice = refused { ask("chats.start", words("folder" to "roof"), projects, made) }
        assertTrue("Which one, without saying a path: $twice", twice.contains("in work") && twice.contains("in old") && "/" !in twice)
        assertTrue(refused { ask("chats.start", words("folder" to "garden"), projects, made) }.contains("books"))
    }

    @Test fun anAnswerThatFailedIsRaisedAndAGoodOneIsNot() {
        assertEquals("Away", RhoOmniChats.problem(RhoOmniChats.failure("Away")))
        assertNull(RhoOmniChats.problem("[]"))
        assertNull(RhoOmniChats.problem("""{"id":"a"}"""))
        val long = RhoOmniChats.answered(RhoOmniCommand.ChatAnswered("a", "Roof", "ä".repeat(20_000)))
        assertTrue(long.encodeToByteArray().size < 12_200)
    }

    /** Through the call: Rho names one thing, the phone does it with its own hands, no other model asked. */
    @Test fun rhoStartsAChatWithThePhonesOwnHands() = voiceTest { h ->
        val made = VoiceFeatureTestSupport.session("ses_new", "", "/front")
        val calls = LockIsolated(listOf<String>())
        val answers = LockIsolated(listOf<String>())
        val state = h.state {
            VoiceFeature.State(server, draftDirectory = "/front", model = null).copy(activeRoute = VoiceRoute.serverRhoOmni)
        }.withPhase(VoiceFeature.State.Phase.Live)
        val store = h.store(state) {
            this[DateClient] = DateClient.constant(Instant.EPOCH)
            this[Clock] = ImmediateClock()
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                modelCatalog = { _, _ -> OpenCodeModelCatalog(models = emptyList(), defaultModel = null) },
                createSession = { _, directory, _ -> calls.append("create $directory"); made },
                getSession = { _, _ -> made },
                sendDeliveredPrompt = { _, sessionID, _, _ -> calls.append("prompt $sessionID"); "msg_1" },
            )
            voiceCall { copy(completeFunction = { callID, output -> answers.append("$callID $output") }) }
        }
        store.exhaustive = false
        // A finished delegation also completes its call with nothing: only what Rho is told counts here.
        fun told() = answers.value.filter { it.substringAfter(' ').isNotEmpty() }
        store.send(VoiceFeature.Action.CallEvent(VoiceCallEvent.FunctionCall("rpc_1", "chats.start", words("message" to "Write the invoice"))))
        // With words to send, nothing happens until they tap the button.
        store.receive(VoiceFeature.Action.ChatAsked::class)
        eventually { told().isNotEmpty() }
        assertEquals(emptyList<String>(), calls.value)
        assertEquals("rpc_1 ${RhoOmniChats.WAITING}", told().first())
        // A second request leaves the card as it is, and a tap for another card does nothing.
        store.send(VoiceFeature.Action.CallEvent(VoiceCallEvent.FunctionCall("rpc_2", "chats.start", words("message" to "And the receipt"))))
        store.receive(VoiceFeature.Action.ChatAsked::class)
        eventually { told().size == 2 }
        assertEquals("rpc_2 ${RhoOmniChats.failure(RhoOmniChats.BUSY)}", told().last())
        store.send(VoiceFeature.Action.ChatAskConfirmed("rpc_2"))
        assertEquals(emptyList<String>(), calls.value)
        store.send(VoiceFeature.Action.ChatAskConfirmed("rpc_1"))
        eventually { calls.value.size == 2 }
        assertEquals(listOf("create /front", "prompt ses_new"), calls.value)
        h.skipInFlightEffects()
    }
}
