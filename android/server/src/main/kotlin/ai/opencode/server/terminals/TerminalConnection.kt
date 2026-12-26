// OpenRho origin: new file.
package ai.opencode.server.terminals

import ai.opencode.core.dependencies.dependency
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import java.io.ByteArrayOutputStream
import java.util.UUID
import kotlin.math.min
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * One terminal on the screen: keeps its line up, takes up again where it broke, and types each key once and in order.
 * What runs there goes on without it.
 */
class TerminalConnection(
    private val server: OpenCodeServer,
    private val id: String,
    private val screen: Screen,
    private val client: TerminalsClient = dependency(TerminalsClient),
) {
    /** The terminal view. Called one after the other. */
    interface Screen {
        /** [isOld]: seen before, so the view must not answer a question in it. */
        suspend fun write(data: ByteArray, isOld: Boolean)
        /** Everything anew in [size]. */
        suspend fun replace(data: ByteArray, size: TerminalSize)
    }

    sealed interface Line {
        data object Connecting : Line
        data object Open : Line
        /** It broke and is tried again; typed keys wait. */
        data object Broken : Line
        data class Over(val reason: Reason, val exitCode: Int? = null) : Line
    }

    enum class Reason {
        /** The program ended. */
        Ended,
        /** The computer doesn't have it any more. */
        Gone,
        /** Terminals are switched off for this phone on the computer, or this phone sees single chats only. */
        NotAllowed,
        /** OpenRho on the computer predates terminals. */
        Unsupported,
        /** The sign-in for this computer is no longer good. */
        SignedOut,
    }

    private val viewer = UUID.randomUUID().toString()
    private val lineState = MutableStateFlow<Line>(Line.Connecting)
    private val terminalState = MutableStateFlow<Terminal?>(null)
    private val typed = ByteArrayOutputStream()
    private val typing = Channel<Unit>(Channel.CONFLATED)
    private val sizing = Channel<Unit>(Channel.CONFLATED)
    @Volatile private var size = TerminalSize(80, 24)
    private var isSizeKnown = false
    private var drawn: Long? = null

    val line: StateFlow<Line> get() = lineState
    val terminal: StateFlow<Terminal?> get() = terminalState

    /** Never waits: the keys go out one request after the other. */
    fun type(data: ByteArray) {
        synchronized(typed) { typed.write(data) }
        typing.trySend(Unit)
    }

    fun resize(size: TerminalSize) {
        if (isSizeKnown && size == this.size) return
        isSizeKnown = true
        this.size = size
        sizing.trySend(Unit)
    }

    /** Runs until the terminal is over or the caller lets go. A size given before goes first, so the screen comes in it. */
    suspend fun run() = coroutineScope {
        if (sizing.tryReceive().isSuccess) try { client.resize(server, id, viewer, size) } catch (_: OpenCodeClientError) { }
        val sender = launch { send() }
        val sizer = launch { for (unit in sizing) try { client.resize(server, id, viewer, size) } catch (_: OpenCodeClientError) { } }
        read()
        sender.cancel()
        sizer.cancel()
    }

    private suspend fun read() {
        var wait = FIRST_WAIT
        while (true) {
            var old = 0L
            try {
                client.stream(server, id, viewer, drawn).collect { event ->
                    when (event) {
                        is TerminalEvent.Opened -> {
                            wait = FIRST_WAIT
                            old = event.terminal.lastSeq ?: 0
                            terminalState.value = event.terminal
                            lineState.value = Line.Open
                            typing.trySend(Unit)
                            sizing.trySend(Unit)
                        }
                        is TerminalEvent.Output -> {
                            screen.write(event.data, isOld = event.place <= old)
                            drawn = event.place
                        }
                        is TerminalEvent.Screen -> {
                            screen.replace(event.data, event.size)
                            drawn = event.place
                        }
                        is TerminalEvent.Changed -> terminalState.value = event.terminal
                        is TerminalEvent.Ended -> {
                            terminalState.value = event.terminal
                            lineState.value = Line.Over(Reason.Ended, event.terminal.exitCode)
                        }
                    }
                }
            } catch (error: OpenCodeClientError) {
                if (lineState.value is Line.Over) return
                over(error)?.let {
                    lineState.value = Line.Over(it)
                    return
                }
            }
            if (lineState.value is Line.Over) return
            lineState.value = Line.Broken
            delay(wait)
            wait = minOf(wait * 2, 5.seconds)
        }
    }

    /** One request at a time, each with everything typed meanwhile. A lost answer is sent again under the same number. */
    private suspend fun send() {
        var n = 0L
        for (unit in typing) {
            while (true) {
                val next = synchronized(typed) {
                    val all = typed.toByteArray()
                    val count = min(all.size, TerminalsClient.MOST_TYPED)
                    typed.reset()
                    typed.write(all, count, all.size - count)
                    all.copyOf(count)
                }
                if (next.isEmpty()) break
                n += 1
                while (!sent(n, next)) {
                    // Taken up again at once when the line is back.
                    if (lineState.value == Line.Open) delay(500.milliseconds) else typing.receive()
                }
            }
        }
    }

    /** False when the same must be sent again. */
    private suspend fun sent(n: Long, data: ByteArray): Boolean = try {
        client.type(server, id, viewer, n, data, size)
        true
    } catch (error: OpenCodeClientError) {
        // The reader says that it's over; a refusal of these very bytes would be the same again.
        error.statusCode != null && !error.isRetryableWaitError
    }
}

private val FIRST_WAIT = 250.milliseconds

private fun over(error: OpenCodeClientError): TerminalConnection.Reason? = when {
    error.refusal == "terminal_gone" -> TerminalConnection.Reason.Gone
    error.refusal == "terminal_ended" -> TerminalConnection.Reason.Ended
    error.refusal == "terminals_off" || error.statusCode == 403 -> TerminalConnection.Reason.NotAllowed
    error.statusCode == 401 -> TerminalConnection.Reason.SignedOut
    error.statusCode == 404 -> TerminalConnection.Reason.Unsupported
    else -> null
}
