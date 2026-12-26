// OpenRho origin: new file. The engine's side is rho `packages/protocol/src/groups/terminals.ts`.
package ai.opencode.server.terminals

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.strings.localized
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeTransport
import ai.opencode.server.R
import ai.opencode.server.internal.WireJson
import ai.opencode.server.live.DataPayload
import ai.opencode.server.live.EventStreamWatchdog
import ai.opencode.server.live.applyCapabilities
import ai.opencode.server.live.encodedBody
import ai.opencode.server.live.perform
import ai.opencode.server.live.request
import ai.opencode.server.live.statusError
import ai.opencode.server.live.streamTransportError
import ai.opencode.server.retry.NetworkRetry
import ai.opencode.server.retry.RequestIdempotency
import ai.opencode.server.retry.TransportFailure
import java.util.Base64
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.plus
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import okhttp3.Request

/** One of the person's own terminals on a computer, as its tile shows it. */
@Serializable
data class Terminal(
    /** Stays the same whether it is open or not. */
    val key: String,
    /** Only while OpenRho has it open. */
    val id: String? = null,
    val name: String? = null,
    val title: String = "",
    val program: String = "",
    val folder: String = "",
    @SerialName("state") val stateName: String = "",
    val stateAt: Long = 0,
    /** The last lines on its screen, plain. */
    val lines: List<String> = emptyList(),
    val cols: Int = 80,
    val rows: Int = 24,
    val tmux: TmuxWindow? = null,
    val lastSeq: Long? = null,
    val exitCode: Int? = null,
    /** The phones that have it open now. */
    val phones: List<String> = emptyList(),
) {
    @Serializable
    data class TmuxWindow(val session: String, val window: String, val index: Int = 0)

    /** [Quiet]: it runs and says nothing. Null is a state this app doesn't know yet. */
    enum class State(val wire: String) { NeedsYou("needs_you"), Working("working"), Quiet("quiet"), Done("done"), Stopped("stopped") }

    val state: State? get() = State.entries.firstOrNull { it.wire == stateName }
}

@Serializable
data class TerminalList(
    /** `ready`, `missing` or `unsupported`. */
    val tmux: String = "",
    val terminals: List<Terminal> = emptyList(),
)

/** What to open: a short name, a tmux window or a command. Nothing of these is the person's own shell. */
@Serializable
data class TerminalOpening(
    val name: String? = null,
    val tmux: TmuxRef? = null,
    val command: String? = null,
    val cwd: String? = null,
    val size: TerminalSize? = null,
) {
    @Serializable
    data class TmuxRef(val session: String, val window: String? = null)
}

@Serializable
data class TerminalSize(val cols: Int, val rows: Int)

/** What one open terminal says. A place is a count of the output's bytes; [Output.place] is where it ends. */
sealed interface TerminalEvent {
    /** Comes first. Output up to its `lastSeq` is old: a question the program asked in there was answered long ago. */
    data class Opened(val terminal: Terminal) : TerminalEvent
    class Output(val place: Long, val data: ByteArray) : TerminalEvent
    /** The whole screen from the start ([isNewSize] false), or as it stands in its new size. */
    class Screen(val place: Long, val size: TerminalSize, val data: ByteArray, val isNewSize: Boolean) : TerminalEvent
    data class Changed(val terminal: Terminal) : TerminalEvent
    data class Ended(val terminal: Terminal) : TerminalEvent
}

/** The person's own terminals on a computer. Errors are [OpenCodeClientError], the engine's reason in `refusal`. */
class TerminalsClient(
    val list: suspend (server: OpenCodeServer) -> TerminalList,
    /** The same one again when it is open already. */
    val open: suspend (server: OpenCodeServer, opening: TerminalOpening) -> Terminal,
    /** Output after [after], or the whole screen first when that is null. Ends with an error when the line breaks. */
    val stream: (server: OpenCodeServer, id: String, viewer: String, after: Long?) -> Flow<TerminalEvent>,
    /** [n] counts up for each viewer; a number the computer has seen is not typed again. */
    val type: suspend (server: OpenCodeServer, id: String, viewer: String, n: Long, data: ByteArray, size: TerminalSize) -> Unit,
    val resize: suspend (server: OpenCodeServer, id: String, viewer: String, size: TerminalSize) -> Unit,
    /** Lets go of it. With [end] a tmux window ends too, with its program. */
    val stop: suspend (server: OpenCodeServer, id: String, end: Boolean) -> Unit,
) {
    companion object Key : DependencyKey<TerminalsClient> {
        /** What the computer takes in one go. */
        const val MOST_TYPED = 32 * 1024

        override val liveValue = TerminalsClient(::requestTerminals, ::openTerminal, ::streamTerminal, ::typeInTerminal, ::resizeTerminal, ::stopTerminal)
        override val testValue: TerminalsClient get() = liveValue
    }
}

private const val TERMINALS = "/api/experimental/terminals"

@Serializable
private data class Typed(val viewer: String, val n: Long, val data: String, val cols: Int, val rows: Int)

@Serializable
private data class Resized(val viewer: String, val cols: Int, val rows: Int)

@Serializable
private data class Stopped(val end: Boolean?)

private suspend fun requestTerminals(server: OpenCodeServer): TerminalList = request<DataPayload<TerminalList>>(TERMINALS, server = server).data

/** A second one of the same name or window is the first one again; a command or a shell would start twice. */
private suspend fun openTerminal(server: OpenCodeServer, opening: TerminalOpening): Terminal {
    val again = opening.name != null || opening.tmux != null
    return request<DataPayload<Terminal>>(
        "$TERMINALS/open", method = "POST", body = encodedBody(opening),
        idempotency = if (again) RequestIdempotency.Idempotent else RequestIdempotency.Unsafe, server = server,
    ).data
}

private suspend fun typeInTerminal(server: OpenCodeServer, id: String, viewer: String, n: Long, data: ByteArray, size: TerminalSize) {
    val body = encodedBody(Typed(viewer, n, Base64.getEncoder().encodeToString(data), size.cols, size.rows))
    perform("$TERMINALS/$id/input", method = "POST", body = body, idempotency = RequestIdempotency.Idempotent, server = server)
}

private suspend fun resizeTerminal(server: OpenCodeServer, id: String, viewer: String, size: TerminalSize) {
    perform(
        "$TERMINALS/$id/resize", method = "POST", body = encodedBody(Resized(viewer, size.cols, size.rows)),
        idempotency = RequestIdempotency.Idempotent, server = server,
    )
}

private suspend fun stopTerminal(server: OpenCodeServer, id: String, end: Boolean) {
    perform("$TERMINALS/$id/stop", method = "POST", body = encodedBody(Stopped(end.takeIf { it })), server = server)
}

/** One long answer, read no faster than it is drawn. */
private fun streamTerminal(server: OpenCodeServer, id: String, viewer: String, after: Long?): Flow<TerminalEvent> = callbackFlow {
    val query = listOf("viewer" to viewer) + listOfNotNull(after?.let { "after" to it.toString() })
    val url = server.endpoint("$TERMINALS/$id/stream", query) ?: throw OpenCodeClientError(localized(R.string.server_error_invalid_url))
    val builder = Request.Builder().url(url).header("Accept", "text/event-stream")
    server.authorize(builder)
    applyCapabilities(builder)
    val call = dependency(OpenCodeTransport).eventStream.newCall(builder.build())
    val scriptedClock = NetworkRetry.clock.current()
    val watchdog = EventStreamWatchdog(scriptedClock ?: Clock.liveValue)
    launch(Dispatchers.IO) {
        try {
            call.execute().use { response ->
                if (response.code !in 200..299) {
                    val refusal = OpenCodeClientError.refusal(response.peekBody(64 * 1024).bytes())
                    throw statusError(response.code, response.header("Retry-After"), refusal = refusal)
                }
                val source = response.body.source()
                while (true) {
                    val line = source.readUtf8Line() ?: break
                    watchdog.noteLine()
                    if (line.startsWith("data:")) terminalEvent(line.substring(5))?.let { send(it) }
                }
            }
            close(OpenCodeClientError.unreachable(TransportFailure.Interrupted))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: OpenCodeClientError) {
            close(error)
        } catch (error: Exception) {
            close(if (watchdog.expiry != null) OpenCodeClientError.unreachable(TransportFailure.TimedOut) else streamTransportError(error))
        }
    }
    watchdog.start(if (scriptedClock == null) this + Dispatchers.Default else this) { call.cancel() }
    awaitClose {
        watchdog.stop()
        call.cancel()
    }
}.buffer(64)

@Serializable
private data class Frame(
    val type: String,
    val terminal: Terminal? = null,
    val seq: Long = 0,
    val data: String? = null,
    val cols: Int = 0,
    val rows: Int = 0,
    val checkpoint: String? = null,
)

/** Null for a kind this app doesn't know. */
internal fun terminalEvent(json: String): TerminalEvent? {
    val frame = try {
        WireJson.decodeFromString(Frame.serializer(), json)
    } catch (_: SerializationException) {
        return null
    }
    fun bytes(text: String) = Base64.getDecoder().decode(text)
    return when (frame.type) {
        "pane" -> frame.terminal?.let(TerminalEvent::Opened)
        "state" -> frame.terminal?.let(TerminalEvent::Changed)
        "exit" -> frame.terminal?.let(TerminalEvent::Ended)
        "output" -> frame.data?.let { TerminalEvent.Output(frame.seq, bytes(it)) }
        "reset", "resize" -> frame.checkpoint?.let {
            TerminalEvent.Screen(frame.seq, TerminalSize(frame.cols, frame.rows), bytes(it), isNewSize = frame.type == "resize")
        }
        else -> null
    }
}
