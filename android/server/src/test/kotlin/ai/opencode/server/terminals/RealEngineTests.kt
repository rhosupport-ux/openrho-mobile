package ai.opencode.server.terminals

import ai.opencode.server.OpenCodeServer
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import kotlin.concurrent.thread
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Against a real computer with a real tmux, only where `TERMINALS_ENGINE` names a file: its address, then its password. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class RealEngineTests {
    private val place = System.getenv("TERMINALS_ENGINE")?.let(::File)?.takeIf { it.canRead() }?.readLines()

    private class Shown : TerminalConnection.Screen {
        private val all = StringBuffer()
        @Volatile var size: TerminalSize? = null
        val text: String get() = all.toString()
        override suspend fun write(data: ByteArray, isOld: Boolean) { all.append(data.decodeToString()) }
        override suspend fun replace(data: ByteArray, size: TerminalSize) { this.size = size; all.append(data.decodeToString()) }
        suspend fun until(words: String) = withTimeout(20.seconds) { while (words !in text) delay(50) }
        fun clear() = all.setLength(0)
    }

    private fun CoroutineScope.show(server: OpenCodeServer, id: String, shown: Shown): Pair<TerminalConnection, Job> {
        val connection = TerminalConnection(server, id, shown, TerminalsClient.liveValue)
        connection.resize(TerminalSize(46, 30))
        return connection to launch(Dispatchers.IO) { connection.run() }
    }

    /** Tests may only talk to this machine itself; the engine may stand beside the build's container. */
    private fun relay(to: URI): ServerSocket = ServerSocket(0, 50, InetAddress.getLoopbackAddress()).also { door ->
        fun pump(from: Socket, into: Socket) = thread(isDaemon = true) {
            runCatching { from.getInputStream().copyTo(into.getOutputStream(), 512) }
            runCatching { into.close() }
        }
        thread(isDaemon = true) {
            runCatching {
                while (true) {
                    val near = door.accept()
                    val far = Socket(to.host, to.port)
                    pump(near, far)
                    pump(far, near)
                }
            }
        }
    }

    @Test fun aRealTmuxFromTheListToTheKeys() = runBlocking {
        assumeTrue("no engine here", place != null)
        val door = relay(URI(place!![0]))
        val server = OpenCodeServer(url = "http://127.0.0.1:${door.localPort}", username = "opencode", password = place[1], name = "Studio")
        val client = TerminalsClient.liveValue
        val tiles = client.list(server).terminals
        assertEquals(listOf("claude-a", "claude-b", "claude-c"), tiles.mapNotNull { it.tmux?.session })
        assertEquals(Terminal.State.NeedsYou, tiles[1].state)

        val menu = client.open(server, TerminalOpening(tmux = TerminalOpening.TmuxRef("claude-c", "0")))
        val shown = Shown()
        val (connection, running) = show(server, menu.id!!, shown)
        shown.until("Last key")
        assertEquals(46, shown.size?.cols)
        assertTrue(shown.text.contains("🌞"))
        connection.type("\t".encodeToByteArray())
        shown.until("Tab")
        connection.type("\u001b[B".encodeToByteArray())
        shown.until("Down")
        connection.type("\r".encodeToByteArray())
        shown.until("Enter: Write")
        running.cancelAndJoin()

        // Closed on the phone, it goes on at the computer; opened again, the same screen is there.
        val again = Shown()
        val (_, second) = show(server, client.open(server, TerminalOpening(tmux = TerminalOpening.TmuxRef("claude-c", "0"))).id!!, again)
        again.until("Enter: Write")
        second.cancelAndJoin()

        val question = client.open(server, TerminalOpening(tmux = TerminalOpening.TmuxRef("claude-b", "0")))
        val asked = Shown()
        val (answer, third) = show(server, question.id!!, asked)
        asked.until("[y/n]")
        answer.type("y\r".encodeToByteArray())
        asked.until("Done.")
        withTimeout(20.seconds) { while (client.list(server).terminals.first { it.tmux?.session == "claude-b" }.state == Terminal.State.NeedsYou) delay(500) }
        third.cancelAndJoin()
        door.close()
    }
}
