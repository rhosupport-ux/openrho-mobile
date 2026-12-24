package ai.opencode.engine

import java.io.File
import java.io.IOException
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PhoneChatTests {
    private val server = MockWebServer().apply { start() }
    private val asked = mutableListOf<ToolQuestion>()
    private val ran = mutableListOf<String>()

    @After fun stop() = server.shutdown()

    private fun answers(vararg pieces: String) {
        server.enqueue(MockResponse().setBody(pieces.joinToString("") { "data: $it\n\n" } + "data: [DONE]\n\n"))
    }

    private fun words(text: String) = """{"choices":[{"delta":{"content":"$text"}}]}"""

    private val wantsWeather = arrayOf(
        """{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"x","function":{"name":"weather","arguments":"{\"city\":"}}]}}]}""",
        """{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\"Paris\"}"}}]}}]}""",
    )

    private fun chat(answer: ToolAnswer = ToolAnswer.Yes, effect: PhoneTool.Effect = PhoneTool.Effect.Reads, history: List<PhoneMessage> = emptyList()) = PhoneChat(
        url = server.url("").toString().removeSuffix("/"), key = "k", instructions = "Be brief.", history = history,
        tools = listOf(PhoneTool("weather", "The weather in a city.", JsonObject(emptyMap()), effect) { ran += it; "Sun" }),
        ask = { asked += it; answer },
    )

    private fun sent() = Json.parseToJsonElement(server.takeRequest().also { assertEquals("Bearer k", it.getHeader("Authorization")) }.body.readUtf8()).jsonObject

    private fun JsonObject.roles() = getValue("messages").jsonArray.map { it.jsonObject.getValue("role").jsonPrimitive.content }

    @Test
    fun wordsArriveAsTheWholeAnswerSoFar() = runBlocking {
        answers(words("Hel"), words("lo"), """{"choices":[],"timings":{"prompt_n":7,"cache_n":30,"predicted_n":2}}""")
        val events = chat().send("Hi").toList()
        assertEquals(listOf(PhoneChatEvent.Text("Hel"), PhoneChatEvent.Text("Hello")), events.dropLast(1))
        val usage = (events.last() as PhoneChatEvent.Finished).usage
        assertEquals(listOf(37, 30, 2), listOf(usage.tokensIn, usage.tokensReused, usage.tokensOut))
        assertEquals(listOf("system", "user"), sent().roles())
    }

    @Test
    fun aToolAsksRunsAndTheAnswerGoesOnFromIt() = runBlocking {
        answers(words("I look. "), *wantsWeather)
        answers(words("Sunny."))
        val events = chat().send("Weather in Paris?").toList()
        assertEquals("""{"city":"Paris"}""", ran.single())
        assertEquals("weather", asked.single().tool)
        assertEquals(
            listOf(
                PhoneChatEvent.Text("I look. "), PhoneChatEvent.ToolStarted("weather", """{"city":"Paris"}"""),
                PhoneChatEvent.ToolFinished("weather", "Sun"), PhoneChatEvent.Text("I look. Sunny."),
            ),
            events.dropLast(1),
        )
        sent()
        val second = sent()
        assertEquals(listOf("system", "user", "assistant", "tool"), second.roles())
        val messages = second.getValue("messages").jsonArray.map { it.jsonObject }
        assertEquals(
            messages[2].getValue("tool_calls").jsonArray[0].jsonObject.getValue("id"),
            messages[3].getValue("tool_call_id"),
        )
    }

    @Test
    fun aNoIsKeptAndTheModelAnswersWithoutTheTool() = runBlocking {
        answers(*wantsWeather)
        answers(words("I can't look."))
        val events = chat(ToolAnswer.No).send("Weather?").toList()
        assertTrue(ran.isEmpty())
        assertTrue(PhoneChatEvent.ToolRefused("weather") in events)
    }

    @Test
    fun alwaysHoldsForReadingButNotForWritingOnceAStrangersTextIsInTheChat() = runBlocking {
        for (effect in PhoneTool.Effect.entries) {
            asked.clear()
            answers(*wantsWeather)
            answers(*wantsWeather)
            answers(words("Done."))
            chat(ToolAnswer.Always, effect).send("Twice.").toList()
            assertEquals(if (effect == PhoneTool.Effect.Reads) 1 else 2, asked.size)
        }
        val gate = ToolGate(always = setOf("send"), history = listOf(PhoneMessage.Tool("mail", "{}", "text of a stranger")))
        assertTrue(gate.mustAsk("send", PhoneTool.Effect.Writes))
        assertFalse(gate.mustAsk("send", PhoneTool.Effect.Reads))
    }

    @Test
    fun anEmptyAnswerAndARefusalOfTheEngineAreErrors() = runBlocking {
        answers(words(" "))
        try {
            chat().send("Hi").toList()
            fail()
        } catch (_: NoAnswer) {}
        server.enqueue(MockResponse().setResponseCode(400).setBody("""{"error":{"message":"the request exceeds the available context size"}}"""))
        try {
            chat().send("Hi").toList()
            fail()
        } catch (error: IOException) {
            assertEquals("the request exceeds the available context size", error.message)
        }
    }

    @Test
    fun theEngineListensOnThisPhoneOnlyAndItsKeyIsNotInTheCommand() {
        val command = PhoneEngine.command(File("/x/libllama-server.so"), File("/m/a.gguf"), port = 4242, window = 8192, threads = 4)
        assertEquals("127.0.0.1", command[command.indexOf("--host") + 1])
        assertTrue("/m/a.gguf" in command)
        assertFalse(command.any { "key" in it })
        assertEquals(listOf(2, 2, 4, 4), listOf(2, 4, 6, 8).map(PhoneEngine::threads))
    }
}
