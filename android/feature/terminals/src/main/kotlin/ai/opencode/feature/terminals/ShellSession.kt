// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.server.OpenCodeServer
import ai.opencode.server.terminals.TerminalConnection
import ai.opencode.server.terminals.TerminalSize
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.connectbot.terminal.ModifierManager
import org.connectbot.terminal.TerminalDimensions
import org.connectbot.terminal.TerminalEmulator
import org.connectbot.terminal.TerminalEmulatorFactory
import kotlin.time.Duration.Companion.seconds

/** One terminal on the screen: the library's emulator, and the line to the computer. [write] and [replace] come from the line, everything else from the main thread. */
internal class ShellSession(server: OpenCodeServer, id: String, onCopy: (String) -> Unit) : TerminalConnection.Screen {
    private val main = Handler(Looper.getMainLooper())
    private val oldOutput = AtomicInteger(0)
    private val firstSize = CompletableDeferred<Unit>()
    @Volatile private var ownSize: TerminalSize? = null
    val keys = StickyKeys()
    val connection = TerminalConnection(server, id, this, terminalsClient(server))

    /** Another device's size, until somebody types here: the letters shrink to show all of it. */
    var foreignSize by mutableStateOf<TerminalSize?>(null)
        private set

    val emulator: TerminalEmulator = TerminalEmulatorFactory.create(
        onKeyboardInput = ::typed,
        onResize = ::laidOut,
        onClipboardCopy = onCopy,
        autoDetectUrls = true,
    )

    /** Waits for the view's size, so the first screen comes in it. */
    suspend fun run() {
        withTimeoutOrNull(1.seconds) { firstSize.await() }
        withContext(Dispatchers.Default) { connection.run() }
    }

    private fun typed(data: ByteArray) {
        // The emulator answers a program's questions this way too. An old question was answered when it was asked.
        if (oldOutput.get() > 0) return
        foreignSize = null
        connection.type(data)
    }

    private fun laidOut(size: TerminalDimensions) {
        if (foreignSize != null) return
        ownSize = TerminalSize(size.columns, size.rows).also(connection::resize)
        firstSize.complete(Unit)
    }

    override suspend fun write(data: ByteArray, isOld: Boolean) {
        if (isOld) oldOutput.incrementAndGet()
        emulator.writeInput(data)
        // Its answers come by this same queue, so they are through when this is.
        if (isOld) main.post { oldOutput.decrementAndGet() }
    }

    override suspend fun replace(data: ByteArray, size: TerminalSize) {
        foreignSize = size.takeIf { it != ownSize }
        emulator.resize(size.rows, size.cols)
        write(RESET + data, isOld = true)
    }

    private companion object {
        val RESET = "\u001bc".encodeToByteArray()
    }
}

/** Ctrl and Alt of the key row: one tap for the next key, a second tap holds it, a third lets go. */
internal class StickyKeys : ModifierManager {
    enum class Hold { Off, Once, Held }

    var ctrl by mutableStateOf(Hold.Off)
        private set
    var alt by mutableStateOf(Hold.Off)
        private set

    fun tapCtrl() { ctrl = ctrl.next() }
    fun tapAlt() { alt = alt.next() }

    /** The library's own bits: Alt 2, Ctrl 4. */
    val bits: Int get() = (if (isAltActive()) 2 else 0) or (if (isCtrlActive()) 4 else 0)

    override fun isCtrlActive() = ctrl != Hold.Off
    override fun isAltActive() = alt != Hold.Off
    override fun isShiftActive() = false

    override fun clearTransients() {
        if (ctrl == Hold.Once) ctrl = Hold.Off
        if (alt == Hold.Once) alt = Hold.Off
    }

    private fun Hold.next() = Hold.entries[(ordinal + 1) % Hold.entries.size]
}
