package ai.opencode.local

import java.io.Closeable
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

/** A small, real MCP server on 127.0.0.1: JSON-RPC over HTTP, two pages of tools, and the mistakes a test needs. */
internal class TinyMcpServer(
    private val tools: List<PhoneConnectorTool> = emptyList(),
    private val pageSize: Int = Int.MAX_VALUE,
    @Volatile var locked: Boolean = false,
    private val redirectTo: String? = null,
    /** What the address for renewing a sign-in answers, with no words. */
    private val tokenStatus: Int = 400,
) : Closeable {
    data class Seen(val method: String, val path: String, val authorization: String?)

    private val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
    val port: Int = server.localPort
    val address: String = "http://127.0.0.1:$port/mcp"
    val seen = CopyOnWriteArrayList<Seen>()

    /** As after a restart: nobody is known until somebody begins again. */
    @Volatile var forgot: Boolean = false

    private val running = AtomicBoolean(true)
    private val accepting = thread(isDaemon = true, name = "tiny-mcp-$port") { accept() }

    private fun accept() {
        while (running.get()) {
            val socket = try {
                server.accept()
            } catch (_: IOException) {
                return
            }
            socket.use { handle(it) }
        }
    }

    private fun handle(socket: Socket) {
        val input = socket.getInputStream().bufferedReader(Charsets.UTF_8)
        val requestLine = input.readLine() ?: return
        val headers = mutableMapOf<String, String>()
        while (true) {
            val line = input.readLine() ?: return
            if (line.isEmpty()) break
            headers[line.substringBefore(':').trim().lowercase()] = line.substringAfter(':').trim()
        }
        val parts = requestLine.split(' ')
        val method = parts.getOrElse(0) { "" }
        val path = parts.getOrElse(1) { "" }
        val length = headers["content-length"]?.toIntOrNull() ?: 0
        val chars = CharArray(length)
        var read = 0
        while (read < length) {
            val count = input.read(chars, read, length - read)
            if (count < 0) break
            read += count
        }
        seen += Seen(method, path, headers["authorization"])

        if (path == "/token") {
            respond(socket, tokenStatus, "")
            return
        }
        if (locked) {
            respond(socket, 401, "", mapOf("WWW-Authenticate" to "Bearer resource_metadata=\"http://127.0.0.1:$port/meta\""))
            return
        }
        if (redirectTo != null) {
            respond(socket, 307, "", mapOf("Location" to redirectTo))
            return
        }
        if (method != "POST") {
            respond(socket, 405, "")
            return
        }
        val message = runCatching { Json.parseToJsonElement(String(chars, 0, read)).jsonObject }.getOrNull()
        if (message == null) {
            respond(socket, 400, "")
            return
        }
        val id = message["id"]
        val name = message["method"]?.jsonPrimitive?.contentOrNull.orEmpty()
        val params = message["params"] as? JsonObject ?: JsonObject(emptyMap())
        if (name == "initialize") forgot = false
        if (forgot) {
            respond(socket, 404, "")
            return
        }
        when (name) {
            "initialize" -> {
                val version = params["protocolVersion"]?.jsonPrimitive?.contentOrNull ?: "2025-06-18"
                respondJson(socket, result(id, buildJsonObject {
                    put("protocolVersion", version)
                    putJsonObject("capabilities") { putJsonObject("tools") {} }
                    putJsonObject("serverInfo") {
                        put("name", "tiny")
                        put("version", "1")
                    }
                }))
            }
            "notifications/initialized" -> respond(socket, 202, "")
            "tools/list" -> {
                val (page, next) = page(params["cursor"]?.jsonPrimitive?.contentOrNull)
                respondJson(socket, result(id, buildJsonObject {
                    put("tools", buildJsonArray {
                        for (tool in page) add(buildJsonObject {
                            put("name", tool.name)
                            put("description", tool.summary)
                            put("inputSchema", tool.schema)
                            if (tool.onlyReads) putJsonObject("annotations") { put("readOnlyHint", true) }
                        })
                    })
                    if (next != null) put("nextCursor", next)
                }))
            }
            "tools/call" -> when (params["name"]?.jsonPrimitive?.contentOrNull) {
                "search" -> respondJson(socket, result(id, text("42", isError = false)))
                "broken" -> respondJson(socket, result(id, text("It broke.", isError = true)))
                else -> respondJson(socket, error(id, -32602, "Unknown tool"))
            }
            else -> respondJson(socket, error(id, -32601, "Method not found"))
        }
    }

    private fun page(cursor: String?): Pair<List<PhoneConnectorTool>, String?> {
        val start = cursor?.removePrefix("page")?.toIntOrNull()?.times(pageSize) ?: 0
        val slice = tools.drop(start).take(pageSize)
        val next = if (start + slice.size < tools.size) "page${start / pageSize + 1}" else null
        return slice to next
    }

    private fun text(value: String, isError: Boolean): JsonObject = buildJsonObject {
        put("content", buildJsonArray {
            add(buildJsonObject {
                put("type", "text")
                put("text", value)
            })
        })
        put("isError", isError)
    }

    private fun result(id: JsonElement?, value: JsonObject): String = buildJsonObject {
        put("jsonrpc", "2.0")
        if (id != null) put("id", id)
        put("result", value)
    }.toString()

    private fun error(id: JsonElement?, code: Int, message: String): String = buildJsonObject {
        put("jsonrpc", "2.0")
        if (id != null) put("id", id)
        putJsonObject("error") {
            put("code", code)
            put("message", message)
        }
    }.toString()

    private fun respondJson(socket: Socket, body: String) = respond(socket, 200, body)

    private fun respond(socket: Socket, status: Int, body: String, headers: Map<String, String> = emptyMap()) {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val reason = when (status) {
            200 -> "OK"
            202 -> "Accepted"
            307 -> "Temporary Redirect"
            400 -> "Bad Request"
            401 -> "Unauthorized"
            404 -> "Not Found"
            405 -> "Method Not Allowed"
            500 -> "Internal Server Error"
            else -> "OK"
        }
        val head = buildString {
            append("HTTP/1.1 $status $reason\r\n")
            append("Content-Type: application/json\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Connection: close\r\n")
            for ((name, value) in headers) append("$name: $value\r\n")
            append("\r\n")
        }
        socket.getOutputStream().write(head.toByteArray(Charsets.UTF_8))
        socket.getOutputStream().write(bytes)
        socket.getOutputStream().flush()
    }

    override fun close() {
        running.set(false)
        try {
            server.close()
        } catch (_: IOException) {
        }
        accepting.join(1000)
    }
}