package ai.opencode.engine

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.FlowCollector
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response

sealed interface PhoneChatEvent {
    /** The whole answer so far, across every tool it used. */
    data class Text(val all: String) : PhoneChatEvent
    data class ToolStarted(val name: String, val argumentsJSON: String) : PhoneChatEvent
    data class ToolFinished(val name: String, val output: String) : PhoneChatEvent
    data class ToolRefused(val name: String) : PhoneChatEvent
    data class Finished(val usage: PhoneChatUsage) : PhoneChatEvent
}

data class PhoneChatUsage(
    val tokensIn: Int = 0,
    /** How much of [tokensIn] was still known from the message before. The rest had to be read again. */
    val tokensReused: Int = 0,
    val tokensOut: Int = 0,
    val secondsToFirstWord: Double = 0.0,
    val seconds: Double = 0.0,
)

/** The model ended without a word. */
class NoAnswer : Exception("The model ended without a word.")

/** One earlier step of a chat that goes on after the app was closed. */
sealed interface PhoneMessage {
    data class Person(val text: String) : PhoneMessage
    data class Model(val text: String) : PhoneMessage
    data class Tool(val name: String, val argumentsJSON: String, val output: String) : PhoneMessage
}

/**
 * One conversation with the model a [PhoneEngine.Running] holds (iOS `PhoneChat`). Tools run only
 * after [ask], by [ToolGate]'s rule.
 */
class PhoneChat(
    private val url: String,
    private val key: String,
    instructions: String,
    history: List<PhoneMessage> = emptyList(),
    tools: List<PhoneTool> = emptyList(),
    always: Set<String> = emptySet(),
    private val ask: suspend (ToolQuestion) -> ToolAnswer,
) {
    constructor(
        engine: PhoneEngine.Running, instructions: String, history: List<PhoneMessage> = emptyList(),
        tools: List<PhoneTool> = emptyList(), always: Set<String> = emptySet(), ask: suspend (ToolQuestion) -> ToolAnswer,
    ) : this(engine.url, engine.key, instructions, history, tools, always, ask)

    private val gate = ToolGate(always, history)
    private val tools = tools.associateBy { it.name }
    private var calls = 0
    private val messages = buildList {
        add(message("system", instructions))
        for (step in history) {
            when (step) {
                is PhoneMessage.Person -> add(message("user", step.text))
                is PhoneMessage.Model -> add(message("assistant", step.text))
                is PhoneMessage.Tool -> {
                    val id = nextID()
                    add(called("", listOf(Call(id, step.name, step.argumentsJSON))))
                    add(result(id, step.output))
                }
            }
        }
    }.toMutableList()

    /** Collect to run it. Cancelling stops the model; the chat then holds half an answer, so start the next one from the written history. */
    fun send(text: String, temperature: Double = 0.7, shape: JsonObject? = null): Flow<PhoneChatEvent> =
        flow { run(text, temperature, shape) }.flowOn(Dispatchers.IO)

    /** With a [shape], a JSON schema, the model can only write an answer that fits it. */
    private suspend fun FlowCollector<PhoneChatEvent>.run(text: String, temperature: Double, shape: JsonObject?) {
        val start = System.nanoTime()
        fun seconds() = (System.nanoTime() - start) / 1e9
        var usage = PhoneChatUsage()
        var said = ""
        messages += message("user", text)
        while (true) {
            val turn = Turn()
            stream(temperature, shape) { chunk ->
                if (turn.take(chunk)) {
                    if (usage.secondsToFirstWord == 0.0) usage = usage.copy(secondsToFirstWord = seconds())
                    emit(PhoneChatEvent.Text(said + turn.text))
                }
            }
            usage = usage.copy(
                tokensIn = usage.tokensIn + turn.read + turn.reused,
                tokensReused = usage.tokensReused + turn.reused,
                tokensOut = usage.tokensOut + turn.written,
            )
            said += turn.text
            val asked = turn.calls()
            if (asked.isEmpty()) {
                if (said.isBlank()) throw NoAnswer()
                messages += message("assistant", turn.text)
                emit(PhoneChatEvent.Finished(usage.copy(seconds = seconds())))
                return
            }
            messages += called(turn.text, asked)
            for (call in asked) messages += result(call.id, output(call))
        }
    }

    private suspend fun FlowCollector<PhoneChatEvent>.output(call: Call): String {
        val tool = tools[call.name] ?: return "There is no tool called ${call.name}."
        if (gate.mustAsk(tool.name)) {
            val answer = ask(ToolQuestion(tool.name, tool.effect, call.arguments, gate.strangersTextInChat))
            gate.record(answer, tool.name)
            if (answer == ToolAnswer.No) {
                emit(PhoneChatEvent.ToolRefused(tool.name))
                return "The person said no to this tool. Answer without it."
            }
        }
        emit(PhoneChatEvent.ToolStarted(tool.name, call.arguments))
        val output = try {
            tool.run(call.arguments).also { gate.sawToolOutput() }
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            "Couldn’t run ${tool.name}."
        }
        emit(PhoneChatEvent.ToolFinished(tool.name, output))
        return output
    }

    private suspend fun stream(temperature: Double, shape: JsonObject?, take: suspend (JsonObject) -> Unit) {
        val body = buildJsonObject {
            put("messages", JsonArray(messages))
            put("temperature", temperature)
            put("stream", true)
            putJsonObject("stream_options") { put("include_usage", true) }
            if (shape != null) {
                putJsonObject("response_format") {
                    put("type", "json_schema")
                    putJsonObject("json_schema") {
                        put("name", "answer")
                        put("strict", true)
                        put("schema", shape)
                    }
                }
            }
            if (tools.isNotEmpty()) put("tools", buildJsonArray { tools.values.forEach { add(described(it)) } })
        }
        val request = Request.Builder().url("$url/v1/chat/completions").header("Authorization", "Bearer $key")
            .post(body.toString().toRequestBody(json)).build()
        val call = client.newCall(request)
        coroutineScope {
            // A read that waits for the next word ends only when its call does.
            val watch = launch(start = CoroutineStart.UNDISPATCHED) { try { awaitCancellation() } finally { call.cancel() } }
            try {
                call.execute().use { read(it, take) }
            } catch (error: IOException) {
                ensureActive()
                throw error
            }
            watch.cancel()
        }
    }

    private suspend fun read(response: Response, take: suspend (JsonObject) -> Unit) {
        if (!response.isSuccessful) throw IOException(said(response.body.string()) ?: "The model answered ${response.code}.")
        val lines = response.body.source()
        while (true) {
            val line = lines.readUtf8Line() ?: break
            if (!line.startsWith("data: ")) continue
            val data = line.removePrefix("data: ")
            if (data == "[DONE]") break
            val chunk = Json.parseToJsonElement(data) as? JsonObject ?: continue
            (chunk["error"] as? JsonObject)?.let { throw IOException(it.text("message") ?: "The model stopped.") }
            take(chunk)
        }
    }

    private data class Call(val id: String, val name: String, val arguments: String)

    /** One answer of the model as its pieces arrive. */
    private inner class Turn {
        var text = ""
        var read = 0
        var reused = 0
        var written = 0
        private val names = sortedMapOf<Int, String>()
        private val arguments = HashMap<Int, StringBuilder>()

        /** Whether the piece added words. */
        fun take(chunk: JsonObject): Boolean {
            (chunk["timings"] as? JsonObject)?.let {
                read = it.int("prompt_n") ?: 0
                reused = it.int("cache_n") ?: 0
                written = it.int("predicted_n") ?: 0
            }
            val delta = ((chunk["choices"] as? JsonArray)?.firstOrNull() as? JsonObject)?.get("delta") as? JsonObject ?: return false
            for (piece in (delta["tool_calls"] as? JsonArray).orEmpty()) {
                val call = piece as? JsonObject ?: continue
                val index = call.int("index") ?: 0
                val function = call["function"] as? JsonObject ?: continue
                function.text("name")?.let { if (it.isNotEmpty()) names[index] = it }
                function.text("arguments")?.let { arguments.getOrPut(index, ::StringBuilder).append(it) }
            }
            val words = delta.text("content").orEmpty()
            text += words
            return words.isNotEmpty()
        }

        fun calls(): List<Call> = names.map { (index, name) -> Call(nextID(), name, arguments[index]?.toString()?.ifBlank { null } ?: "{}") }
    }

    private fun nextID() = "call_${calls++}"

    private companion object {
        val json = "application/json".toMediaType()

        /** A slow phone may think for minutes before its first word: the person has a stop button, we set no limit. */
        val client = OkHttpClient.Builder().connectTimeout(5, TimeUnit.SECONDS).readTimeout(0, TimeUnit.SECONDS).build()

        fun JsonObject.text(name: String): String? = (this[name] as? JsonPrimitive)?.contentOrNull
        fun JsonObject.int(name: String): Int? = (this[name] as? JsonPrimitive)?.let { it.intOrNull ?: it.doubleOrNull?.toInt() }

        fun said(body: String): String? =
            runCatching { ((Json.parseToJsonElement(body) as? JsonObject)?.get("error") as? JsonObject)?.text("message") }.getOrNull()

        fun message(role: String, text: String): JsonObject = buildJsonObject {
            put("role", role)
            put("content", text)
        }

        fun result(id: String, output: String): JsonObject = buildJsonObject {
            put("role", "tool")
            put("tool_call_id", id)
            put("content", output)
        }

        fun called(text: String, calls: List<Call>): JsonObject = buildJsonObject {
            put("role", "assistant")
            put("content", if (text.isEmpty()) JsonNull else JsonPrimitive(text))
            put("tool_calls", buildJsonArray {
                for (call in calls) {
                    add(buildJsonObject {
                        put("id", call.id)
                        put("type", "function")
                        putJsonObject("function") {
                            put("name", call.name)
                            put("arguments", call.arguments)
                        }
                    })
                }
            })
        }

        fun described(tool: PhoneTool): JsonElement = buildJsonObject {
            put("type", "function")
            putJsonObject("function") {
                put("name", tool.name)
                put("description", tool.summary)
                put("parameters", tool.schema)
            }
        }
    }
}
