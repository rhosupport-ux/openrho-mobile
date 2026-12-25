package ai.opencode.local

import ai.opencode.core.strings.localized
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.friendlyName
import ai.opencode.server.live.requestImportSession
import ai.opencode.server.model.OpenCodeModelRef
import ai.opencode.server.model.OpenCodeToolCall
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject

/**
 * "Continue on My Mac" (iOS `HandOver`): a chat with the phone's own model goes on at a paired computer.
 *
 * The computer gets a copy with everything said so far and answers with its own model from the next message on.
 * The chat on the phone stays, and can be handed over again later.
 */
object HandOver {
    /** Sends the chat; returns its identifier there, or null when it couldn't. What went wrong is said in the chat itself. */
    suspend fun run(
        id: String,
        computer: OpenCodeServer,
        phone: LocalServer,
        network: OpenCodeClient,
        send: suspend (OpenCodeServer, JsonObject) -> Unit = ::requestImportSession,
    ): String? =
        try {
            val directory = network.listDirectory(computer, null).directory
            if (directory.isEmpty()) throw OpenCodeClientError(localized(R.string.local_computer_silent, computer.friendlyName))
            val copy = HandOverCopy(phone.whole(id), directory)
            send(computer, copy.body)
            copy.id
        } catch (error: OpenCodeClientError) {
            val old = error.statusCode == 404 || error.isUnsupported
            val words = if (old) localized(R.string.local_hand_over_too_old, computer.friendlyName)
            else localized(R.string.local_hand_over_failed, computer.friendlyName, error.message)
            try {
                phone.note(id, words)
            } catch (_: OpenCodeClientError) {
                // The chat itself is gone; there is nowhere left to say it.
            }
            null
        }
}

/** The chat as the computer's import takes it. Every copy has identifiers of its own: a computer refuses one it knows. */
class HandOverCopy(chat: LocalServer.Chat, directory: String, now: Long = System.currentTimeMillis(), newID: (String) -> String = ::newID) {
    val id: String = newID("ses_")

    // The phone keeps no time for each message; the computer sorts by it, so they stand one millisecond apart.
    private val start = now - chat.messages.size

    val body: JsonObject = buildJsonObject {
        putJsonObject("info") {
            put("id", id)
            put("title", chat.session.title)
            put("projectID", LocalServer.PROJECT_ID)
            put("cost", 0)
            putJsonObject("tokens") {
                put("input", 0)
                put("output", 0)
                put("reasoning", 0)
                putJsonObject("cache") {
                    put("read", 0)
                    put("write", 0)
                }
            }
            putJsonObject("time") {
                put("created", start)
                put("updated", now)
            }
            putJsonObject("location") { put("directory", directory) }
        }
        put("messages", buildJsonArray {
            chat.messages.forEachIndexed { index, message -> message(message, newID("msg_"), start + index, chat.session.model)?.let(::add) }
        })
        putJsonObject("location") { put("directory", directory) }
    }

    private companion object {
        /** An identifier the app's own links and notices take: no hyphens. */
        fun newID(kind: String): String = kind + UUID.randomUUID().toString().replace("-", "")

        fun message(message: LocalServer.Message, id: String, at: Long, model: OpenCodeModelRef?): JsonObject? = when (val said = message.body) {
            is LocalServer.Message.Body.Person -> buildJsonObject {
                put("id", id)
                put("type", "user")
                put("text", said.text)
                putJsonObject("time") { put("created", at) }
            }
            is LocalServer.Message.Body.Answer -> {
                val content = said.parts.mapNotNull { part(it, at) }
                if (content.isEmpty()) null
                else buildJsonObject {
                    put("id", id)
                    put("type", "assistant")
                    put("agent", "build")
                    putJsonObject("model") {
                        put("id", model?.id ?: "phone")
                        put("providerID", LocalServer.PROJECT_ID)
                    }
                    put("content", buildJsonArray { content.forEach(::add) })
                    putJsonObject("time") {
                        put("created", at)
                        put("completed", at)
                    }
                }
            }
        }

        /** A tool that didn’t finish has nothing to tell the next model. */
        fun part(part: LocalServer.Message.Part, at: Long): JsonObject? = when (part) {
            is LocalServer.Message.Part.Text -> buildJsonObject {
                put("type", "text")
                put("text", part.text)
            }
            is LocalServer.Message.Part.Tool -> {
                val call = part.call
                if (call.status != OpenCodeToolCall.Status.Completed) null
                else buildJsonObject {
                    put("type", "tool")
                    put("id", call.callID)
                    put("name", call.name)
                    putJsonObject("state") {
                        put("status", "completed")
                        put("input", if (call.input.obj == null) JsonObject(emptyMap()) else Json.parseToJsonElement(call.input.compactText))
                        putJsonArray("content") {
                            addJsonObject {
                                put("type", "text")
                                put("text", call.output.joinToString("\n"))
                            }
                        }
                    }
                    putJsonObject("time") {
                        put("created", at)
                        put("ran", at)
                        put("completed", at)
                    }
                }
            }
        }
    }
}
