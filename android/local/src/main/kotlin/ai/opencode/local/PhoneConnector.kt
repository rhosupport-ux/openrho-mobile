package ai.opencode.local

import ai.opencode.core.dependencies.dependency
import ai.opencode.engine.PhoneTool
import ai.opencode.server.OpenCodeTransport
import io.ktor.client.HttpClient
import io.ktor.client.engine.okhttp.OkHttp
import io.ktor.client.plugins.HttpSend
import io.ktor.client.plugins.plugin
import io.ktor.client.plugins.sse.SSE
import io.ktor.client.request.HttpRequestBuilder
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsText
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.Url
import io.ktor.http.takeFrom
import io.modelcontextprotocol.kotlin.sdk.client.Client
import io.modelcontextprotocol.kotlin.sdk.client.ClientOptions
import io.modelcontextprotocol.kotlin.sdk.client.StreamableHttpClientTransport
import io.modelcontextprotocol.kotlin.sdk.client.StreamableHttpError
import io.modelcontextprotocol.kotlin.sdk.client.VersionNegotiationMode
import io.modelcontextprotocol.kotlin.sdk.types.CallToolRequest
import io.modelcontextprotocol.kotlin.sdk.types.CallToolRequestParams
import io.modelcontextprotocol.kotlin.sdk.types.Implementation
import io.modelcontextprotocol.kotlin.sdk.types.ListToolsRequest
import io.modelcontextprotocol.kotlin.sdk.types.McpException
import io.modelcontextprotocol.kotlin.sdk.types.PaginatedRequestParams
import io.modelcontextprotocol.kotlin.sdk.types.RPCError
import io.modelcontextprotocol.kotlin.sdk.types.TextContent
import io.modelcontextprotocol.kotlin.sdk.types.ToolSchema
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.ConnectionPool
import okhttp3.Dispatcher
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient

/** A tool as its server describes it. The app keeps these, so a chat starts without asking any server. */
@Serializable
data class PhoneConnectorTool(
    val name: String,
    val summary: String,
    val schema: JsonObject,
    /** The server says this tool changes nothing. Only believed of servers we run. */
    val onlyReads: Boolean = false,
)

/**
 * How the person signs in to a server that asks for it. The app only shows the page.
 *
 * [keptAs] names the sign-in in the phone's keychain, one for each connector. [returnsTo] is https,
 * or http on the phone itself. [page] is null in a chat: a sign-in page never opens in the middle of
 * an answer.
 */
class PhoneSignIn(
    val keptAs: String,
    val returnsTo: String = "http://127.0.0.1/",
    val page: Page? = null,
) {
    /** Shows the page and gives back the address it ended at, which starts with [returnsTo]. */
    fun interface Page {
        suspend fun show(page: String, returnsTo: String): String
    }
}

/** Why something with a connector didn't work. Plain words live in [PhoneConnectorProblem]. */
sealed class PhoneConnectorError(message: String) : Exception(message) {
    /** The server wants a sign-in, and nobody was asked for one. */
    object SignInNeeded : PhoneConnectorError("The connector needs a sign-in.")

    /** The person closed the sign-in page. */
    object SignInClosed : PhoneConnectorError("The sign-in was closed.")

    /** The server wants something our sign-in can't give, mostly a key from its maker. */
    object KeyNeeded : PhoneConnectorError("The connector needs a key.")

    object NoAnswer : PhoneConnectorError("Nothing answered.")

    /** Something answered that isn't a connector. */
    object NotAConnector : PhoneConnectorError("That is not a connector.")
}

/**
 * One MCP server, reached by its address straight from the phone. It gives its tools in the shape
 * [ai.opencode.engine.PhoneChat] takes.
 *
 * One connection serves all its tools; a failed one is forgotten, so the next call tries again.
 */
class PhoneConnector(
    private val address: String,
    private val appName: String,
    private val appVersion: String,
    /** Believe this server when it says a tool only reads. For servers we run; any other server could lie. */
    private val trusted: Boolean = false,
    /** For servers with a sign-in of their own. Leave it out when [headers] brings a key. */
    private val signIn: PhoneSignIn? = null,
    /** Asked before every request, so a key can live in the app's keychain and is never kept here. */
    private val headers: suspend () -> Map<String, String> = { emptyMap() },
    /** The app's one OkHttp client, which the MCP SDK's Ktor engine uses. */
    private val http: OkHttpClient = dependency(OpenCodeTransport).request,
) {
    private class Open(val client: Client, val ktor: HttpClient)

    private val lock = Mutex()
    private var open: Open? = null

    /** All tools of the server. The app still decides which of them a chat gets. */
    suspend fun list(): List<PhoneConnectorTool> {
        val open = connect()
        return try {
            list(open.client)
        } catch (error: Throwable) {
            forget(open, error)
            throw plain(error)
        }
    }

    private suspend fun list(client: Client): List<PhoneConnectorTool> {
        val all = mutableListOf<PhoneConnectorTool>()
        var cursor: String? = null
        do {
            val page = client.listTools(ListToolsRequest(PaginatedRequestParams(cursor = cursor)))
            for (tool in page.tools) {
                val schema = Json.parseToJsonElement(Json.encodeToString(ToolSchema.serializer(), tool.inputSchema)).jsonObject
                all += PhoneConnectorTool(
                    name = tool.name,
                    summary = tool.description ?: tool.title ?: tool.name,
                    schema = schema,
                    onlyReads = tool.annotations?.readOnlyHint == true,
                )
            }
            cursor = page.nextCursor
        } while (cursor != null)
        return all
    }

    /** A listed tool for a chat. The server is first asked when the model uses it. */
    fun tool(tool: PhoneConnectorTool, named: String? = null): PhoneTool = PhoneTool(
        name = named ?: tool.name,
        summary = tool.summary,
        schema = tool.schema,
        effect = if (trusted && tool.onlyReads) PhoneTool.Effect.Reads else PhoneTool.Effect.Writes,
    ) { arguments -> call(tool.name, arguments) }

    suspend fun tools(): List<PhoneTool> = list().map { tool(it) }

    suspend fun close() {
        end(lock.withLock { this.open.also { this.open = null } } ?: return)
    }

    private suspend fun end(open: Open) {
        try {
            open.client.close()
        } catch (_: Exception) {
        }
        open.ktor.close()
    }

    /** A server's own "no" keeps the connection; anything else that failed drops it, so the next call starts anew. */
    private suspend fun forget(failed: Open, error: Throwable) {
        currentCoroutineContext().ensureActive()
        if (error is McpException && plain(error) !is PhoneConnectorError.SignInNeeded && !failed.lost(error)) return
        val ours = lock.withLock { (open === failed).also { if (it) open = null } }
        if (ours) end(failed)
    }

    /** The SDK gives a broken line as an [McpException] too, with what broke it as its cause. */
    private fun Open.lost(error: McpException): Boolean = error.cause != null || client.transport == null ||
        error.code == RPCError.ErrorCode.CONNECTION_CLOSED || error.code == RPCError.ErrorCode.REQUEST_TIMEOUT

    private suspend fun call(name: String, argumentsJSON: String): String {
        val open = try {
            connect()
        } catch (error: PhoneConnectorError) {
            if (error == PhoneConnectorError.SignInNeeded) return SIGN_IN_AGAIN
            throw error
        }
        val arguments = runCatching { Json.parseToJsonElement(argumentsJSON).jsonObject }.getOrElse { JsonObject(emptyMap()) }
        val result = try {
            open.client.callTool(CallToolRequest(CallToolRequestParams(name = name, arguments = arguments)))
        } catch (error: Throwable) {
            forget(open, error)
            if (plain(error) == PhoneConnectorError.SignInNeeded) return SIGN_IN_AGAIN
            throw error
        }
        val text = result.content.filterIsInstance<TextContent>().joinToString("\n") { it.text }
        if (result.isError == true) return "The tool reports a mistake: $text"
        if (text.isNotEmpty()) return text
        result.structuredContent?.let { return it.toString() }
        return "The tool sent something that is not text."
    }

    /** One connection for all; a failed one is forgotten, so the next call tries again. */
    private suspend fun connect(): Open = lock.withLock {
        open?.let { return it }
        try {
            open().also { this.open = it }
        } catch (error: Throwable) {
            throw plain(error)
        }
    }

    private suspend fun open(): Open {
        val endpoint = address.toHttpUrlOrNull() ?: throw PhoneConnectorError.NotAConnector
        val ktor = ktorClient(endpoint)
        val client = Client(
            Implementation(name = appName, version = appVersion),
            ClientOptions(versionNegotiation = VersionNegotiationMode.Legacy),
        )
        try {
            client.connect(StreamableHttpClientTransport(client = ktor, url = address))
        } catch (error: Throwable) {
            try {
                client.close()
            } catch (_: Exception) {
            }
            ktor.close()
            throw error
        }
        return Open(client, ktor)
    }

    /**
     * Adds the key or sign-in only at the connector's own origin, follows redirects by hand, and
     * signs in on a 401 when a page is allowed.
     */
    private fun ktorClient(endpoint: HttpUrl): HttpClient {
        // Ktor's OkHttp engine shuts its client's dispatcher down on close: its own, so a closed
        // connector leaves the app's client alone.
        val base = http.newBuilder()
            .dispatcher(Dispatcher().apply { maxRequestsPerHost = 8 })
            .connectionPool(ConnectionPool())
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
        val auth = signIn?.let { PhoneConnectorAuth(endpoint, it, http) }
        val ktor = HttpClient(OkHttp) {
            engine { preconfigured = base }
            install(SSE)
        }
        ktor.plugin(HttpSend).intercept { request ->
            val body = request.body
            var hops = 0
            var signedIn = false
            while (true) {
                val here = request.url.build()
                val own = sameOrigin(here, endpoint)
                request.headers.remove("Authorization")
                if (own) {
                    for ((name, value) in headers()) request.headers[name] = value
                    if (request.headers["Authorization"] == null) {
                        auth?.currentToken()?.let { request.headers["Authorization"] = "Bearer $it" }
                    }
                }
                val call = execute(request)
                val response = call.response
                val status = response.status.value
                if (status in 300..399 && hops < MAX_REDIRECTS) {
                    val location = response.headers["Location"]
                    if (location != null) {
                        runCatching { response.bodyAsText() }
                        val next = resolve(here, location) ?: return@intercept call
                        if (next.toString().toHttpUrlOrNull()?.let { reachable(it, endpoint) } != true) throw PhoneConnectorError.NotAConnector
                        request.url.takeFrom(next.toString())
                        if (status == HttpStatusCode.MovedPermanently.value || status == HttpStatusCode.Found.value ||
                            status == HttpStatusCode.SeeOther.value
                        ) {
                            request.method = HttpMethod.Get
                            request.setBody(ByteArray(0))
                        } else {
                            request.setBody(body)
                        }
                        hops++
                        continue
                    }
                }
                if (status == 401 && request.method == HttpMethod.Post && own) {
                    if (auth == null) {
                        runCatching { response.bodyAsText() }
                        throw PhoneConnectorError.KeyNeeded
                    }
                    if (signedIn) {
                        runCatching { response.bodyAsText() }
                        throw PhoneConnectorError.SignInNeeded
                    }
                    runCatching { response.bodyAsText() }
                    auth.signIn(response.headers["WWW-Authenticate"])
                    request.setBody(body)
                    signedIn = true
                    continue
                }
                return@intercept call
            }
            error("unreachable")
        }
        return ktor
    }

    private fun sameOrigin(here: Url, own: HttpUrl): Boolean =
        here.protocol.name == own.scheme && here.host == own.host && here.port == own.port

    private fun resolve(here: Url, location: String): java.net.URI? = try {
        java.net.URI(here.toString()).resolve(location)
    } catch (_: IllegalArgumentException) {
        null
    }

    private fun plain(error: Throwable): Throwable {
        var cause: Throwable? = error
        while (cause != null) {
            when (cause) {
                is PhoneConnectorError -> return cause
                is CancellationException -> return cause
                is StreamableHttpError -> return when (cause.code) {
                    401 -> if (signIn != null) PhoneConnectorError.SignInNeeded else PhoneConnectorError.KeyNeeded
                    else -> PhoneConnectorError.NotAConnector
                }
                is UnknownHostException, is ConnectException, is SocketTimeoutException, is SSLException, is InterruptedIOException ->
                    return PhoneConnectorError.NoAnswer
            }
            cause = cause.cause
        }
        return PhoneConnectorError.NotAConnector
    }

    private companion object {
        const val MAX_REDIRECTS = 5

        /** Said to the model, never shown as a page: a chat has no room for a sign-in. */
        const val SIGN_IN_AGAIN =
            "This connector needs a new sign-in. Tell the person to sign in again in Settings, Connectors on this phone."
    }
}
