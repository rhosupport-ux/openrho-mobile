package ai.opencode.engine

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.util.Log
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.net.URI
import java.security.MessageDigest
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** On a real phone: gets a small model, starts the maker's engine, talks to it, uses a tool, lets go. Lines start with "PHONE|". */
class PhoneEngineTests {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun say(line: String) {
        Log.i("PhoneEngine", "PHONE|$line")
    }

    @Test
    fun aModelOnThisPhoneAnswersAndUsesATool() = runBlocking {
        val memory = ActivityManager.MemoryInfo().also { (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(it) }
        say("phone|${Build.MANUFACTURER} ${Build.MODEL}|Android ${Build.VERSION.RELEASE}|${Runtime.getRuntime().availableProcessors()} cores|memory ${memory.totalMem / 1_000_000} MB")
        for (model in MODELS) {
            if (memory.totalMem < model.needs) {
                say("${model.name}|skipped, too little memory")
                continue
            }
            val file = get(model)
            val start = System.nanoTime()
            val engine = PhoneEngine(context).start(file)
            say("${model.name}|ready after|${"%.1f".format((System.nanoTime() - start) / 1e9)} s")
            val asked = mutableListOf<ToolQuestion>()
            val weather = PhoneTool(
                "get_weather", "Tells the weather in a city right now.",
                Json.parseToJsonElement("""{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}""").jsonObject,
                PhoneTool.Effect.Reads,
            ) { "18 degrees, light rain" }
            fun chat(tools: List<PhoneTool>) = PhoneChat(engine, "You are a helpful assistant. Answer in one or two sentences.", tools = tools) {
                asked += it
                ToolAnswer.Yes
            }
            val plain = chat(emptyList())
            val paris = plain.ask(model.name, "What is the capital of France?")
            assertTrue(paris, "Paris" in paris)
            plain.ask(model.name, "And how many people live there?")
            plain.ask(model.name, "Write a short story of about 150 words about a bear who learns to sail.")
            if (model.tools) {
                val rain = chat(listOf(weather)).ask(model.name, "What is the weather in Berlin?")
                say("${model.name}|asked|$asked")
                assertEquals("get_weather", asked.firstOrNull()?.tool)
                assertTrue(rain, "18" in rain || "rain" in rain)
            }
            engine.close()
            assertFalse(engine.isAlive)
            say("${model.name}|let go")
            file.delete()
        }
    }

    private suspend fun PhoneChat.ask(model: String, text: String): String {
        val events = send(text, temperature = 0.0).toList()
        val answer = events.filterIsInstance<PhoneChatEvent.Text>().last().all
        val usage = (events.last() as PhoneChatEvent.Finished).usage
        val speed = usage.tokensOut / (usage.seconds - usage.secondsToFirstWord).coerceAtLeast(0.01)
        say("$model|first word ${"%.2f".format(usage.secondsToFirstWord)} s|all ${"%.1f".format(usage.seconds)} s|${"%.1f".format(speed)} a second|in ${usage.tokensIn}, known ${usage.tokensReused}, out ${usage.tokensOut}|$text|${answer.replace("\n", " ").take(200)}")
        return answer
    }

    private class Model(val name: String, val address: String, val sha256: String, val needs: Long, val tools: Boolean)

    private fun get(model: Model): File {
        val file = File(context.filesDir, "model.gguf")
        val digest = MessageDigest.getInstance("SHA-256")
        val start = System.nanoTime()
        URI(model.address).toURL().openStream().use { source ->
            file.outputStream().use { target ->
                val buffer = ByteArray(1 shl 20)
                while (true) {
                    val read = source.read(buffer)
                    if (read < 0) break
                    digest.update(buffer, 0, read)
                    target.write(buffer, 0, read)
                }
            }
        }
        assertEquals(model.sha256, digest.digest().joinToString("") { "%02x".format(it) })
        say("${model.name}|here after|${"%.0f".format((System.nanoTime() - start) / 1e9)} s|${file.length() / 1_000_000} MB")
        return file
    }

    private companion object {
        val MODELS = listOf(
            Model(
                "Qwen3.5 0.8B",
                "https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/6ab461498e2023f6e3c1baea90a8f0fe38ab64d0/Qwen3.5-0.8B-Q4_K_M.gguf",
                "bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517", needs = 0, tools = false,
            ),
            Model(
                "Qwen3.5 4B",
                "https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf",
                "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4", needs = 7_000_000_000, tools = true,
            ),
        )
    }
}
