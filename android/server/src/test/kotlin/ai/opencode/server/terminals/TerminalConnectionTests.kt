package ai.opencode.server.terminals

import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.retry.TransportFailure
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

class TerminalConnectionTests {
    private val server = OpenCodeServer(url = "http://studio.invalid:4096", username = "u", password = "p")
    private val tile = Terminal(key = "tmux:claude-a", id = "pty_1", stateName = "working", lastSeq = 5)

    private class Shown : TerminalConnection.Screen {
        val log = mutableListOf<String>()
        override suspend fun write(data: ByteArray, isOld: Boolean) { log += (if (isOld) "old " else "") + data.decodeToString() }
        override suspend fun replace(data: ByteArray, size: TerminalSize) { log += "all ${size.cols}x${size.rows} ${data.decodeToString()}" }
    }

    private class Computer(val answers: ArrayDeque<List<Any>>) {
        val places = mutableListOf<Long?>()
        val typed = mutableListOf<Pair<Long, String>>()
        val sizes = mutableListOf<TerminalSize>()
        val refusals = ArrayDeque<OpenCodeClientError>()

        /** Each stream sends one answer's events; an error in it breaks the line, else it stays open. */
        val client = TerminalsClient(
            list = { TerminalList() },
            open = { _, _ -> error("not asked") },
            stream = { _, _, _, after ->
                flow {
                    places += after
                    for (step in answers.removeFirstOrNull().orEmpty()) if (step is TerminalEvent) emit(step) else throw step as Throwable
                    awaitCancellation()
                }
            },
            type = { _, _, _, n, data, _ ->
                typed += n to data.decodeToString()
                refusals.removeFirstOrNull()?.let { throw it }
            },
            resize = { _, _, _, size -> sizes += size },
            stop = { _, _, _ -> },
        )
    }

    private val broken = OpenCodeClientError.unreachable(TransportFailure.Interrupted)
    private fun out(place: Long, text: String) = TerminalEvent.Output(place, text.encodeToByteArray())

    private fun TestScope.start(vararg answers: List<Any>): Triple<TerminalConnection, Computer, Shown> {
        val computer = Computer(ArrayDeque(answers.toList()))
        val shown = Shown()
        val connection = TerminalConnection(server, "pty_1", shown, computer.client)
        backgroundScope.launch { connection.run() }
        runCurrent()
        return Triple(connection, computer, shown)
    }

    @Test fun takesUpAgainWhereItBrokeAndMarksWhatWasSeen() = runTest {
        val (connection, computer, shown) = start(
            listOf(
                TerminalEvent.Opened(tile), TerminalEvent.Screen(3, TerminalSize(80, 24), "abc".encodeToByteArray(), isNewSize = false),
                out(5, "de"), out(6, "f"), broken,
            ),
            listOf(TerminalEvent.Opened(tile.copy(lastSeq = 8)), out(8, "gh"), out(9, "i")),
        )
        assertEquals(listOf("all 80x24 abc", "old de", "f"), shown.log)
        assertEquals(TerminalConnection.Line.Broken, connection.line.value)
        advanceTimeBy(1_000)
        assertEquals(listOf(null, 6L), computer.places)
        assertEquals(listOf("old gh", "i"), shown.log.takeLast(2))
        assertEquals(TerminalConnection.Line.Open, connection.line.value)
    }

    @Test fun aLostAnswerIsSentAgainUnderTheSameNumberAndNothingIsTornOrDoubled() = runTest {
        val (connection, computer, _) = start(listOf(TerminalEvent.Opened(tile)))
        computer.refusals += broken
        connection.type("l".encodeToByteArray())
        runCurrent()
        connection.type("s".encodeToByteArray())
        connection.type("\r".encodeToByteArray())
        advanceTimeBy(2_000)
        assertEquals(listOf(1L to "l", 1L to "l", 2L to "s\r"), computer.typed)
    }

    @Test fun aBusyProgramGetsTheSameNumberLater() = runTest {
        val (connection, computer, _) = start(listOf(TerminalEvent.Opened(tile)))
        computer.refusals += OpenCodeClientError("busy", statusCode = 429)
        connection.type("x".encodeToByteArray())
        advanceTimeBy(1_000)
        assertEquals(listOf(1L to "x", 1L to "x"), computer.typed)
    }

    @Test fun aLongPasteGoesInPieces() = runTest {
        val (connection, computer, _) = start(listOf(TerminalEvent.Opened(tile)))
        val paste = "0123456789".repeat(7_000)
        connection.type(paste.encodeToByteArray())
        runCurrent()
        assertEquals(paste, computer.typed.joinToString("") { it.second })
        assertEquals(listOf(1L, 2L, 3L), computer.typed.map { it.first })
        assertEquals(true, computer.typed.all { it.second.length <= TerminalsClient.MOST_TYPED })
    }

    @Test fun eachNoSaysWhichOneAndIsNotAskedAgain() = runTest {
        val refusals = mapOf(
            OpenCodeClientError("", statusCode = 403, refusal = "terminals_off") to TerminalConnection.Reason.NotAllowed,
            OpenCodeClientError("", statusCode = 404, refusal = "terminal_gone") to TerminalConnection.Reason.Gone,
            OpenCodeClientError("", statusCode = 409, refusal = "terminal_ended") to TerminalConnection.Reason.Ended,
            OpenCodeClientError("", statusCode = 404) to TerminalConnection.Reason.Unsupported,
            OpenCodeClientError("", statusCode = 401) to TerminalConnection.Reason.SignedOut,
        )
        for ((refusal, reason) in refusals) {
            val (connection, computer, _) = start(listOf(refusal))
            advanceTimeBy(20_000)
            assertEquals(TerminalConnection.Line.Over(reason), connection.line.value)
            assertEquals(1, computer.places.size)
        }
    }

    @Test fun theProgramEndsWithItsCode() = runTest {
        val (connection, computer, _) = start(listOf(TerminalEvent.Opened(tile), TerminalEvent.Ended(tile.copy(stateName = "stopped", exitCode = 2)), broken))
        advanceTimeBy(20_000)
        assertEquals(TerminalConnection.Line.Over(TerminalConnection.Reason.Ended, 2), connection.line.value)
        assertEquals(1, computer.places.size)
    }

    @Test fun aLineThatBreaksAtOnceIsNotTriedWithoutAPause() = runTest {
        val (_, computer, _) = start(*Array(200) { listOf(TerminalEvent.Opened(tile), broken) })
        advanceTimeBy(2_000)
        assertEquals(true, computer.places.size in 5..10)
    }

    @Test fun theSizeKnownBeforeGoesFirst() = runTest {
        val computer = Computer(ArrayDeque(listOf(listOf(TerminalEvent.Opened(tile)))))
        val order = mutableListOf<String>()
        val client = TerminalsClient(
            list = computer.client.list, open = computer.client.open, type = computer.client.type, stop = computer.client.stop,
            stream = { server, id, viewer, after -> order += "stream"; computer.client.stream(server, id, viewer, after) },
            resize = { _, _, _, size -> order += "${size.cols}x${size.rows}" },
        )
        val connection = TerminalConnection(server, "pty_1", Shown(), client)
        connection.resize(TerminalSize(45, 50))
        backgroundScope.launch { connection.run() }
        runCurrent()
        assertEquals(listOf("45x50", "stream"), order.take(2))
    }

    @Test fun theSizeIsSaidAgainWhenTheLineIsBack() = runTest {
        val (connection, computer, _) = start(listOf(TerminalEvent.Opened(tile), broken), listOf(TerminalEvent.Opened(tile)))
        connection.resize(TerminalSize(40, 60))
        advanceTimeBy(1_000)
        assertEquals(TerminalSize(40, 60), computer.sizes.last())
    }
}
