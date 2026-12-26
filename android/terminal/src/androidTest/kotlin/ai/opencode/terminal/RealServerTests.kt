package ai.opencode.terminal

import android.graphics.Bitmap
import android.os.SystemClock
import android.util.Log
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.concurrent.ConcurrentLinkedQueue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.connectbot.terminal.Terminal
import org.connectbot.terminal.TerminalEmulator
import org.connectbot.terminal.TerminalEmulatorFactory
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test

private const val ENTER = 1 // VTERM_KEY_ENTER

/** Against a real ssh server with tmux, given as `-e server host:port:user`. Without one nothing here runs. */
class RealServerTests {
    @get:Rule val screen = createComposeRule()
    private val server = InstrumentationRegistry.getArguments().getString("server")?.split(":")
    private val folder: File = InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null)!!
    private val key = PhoneKey("terminal.test")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private fun address(): SshAddress { assumeTrue(server != null); return SshAddress(server!![0], server[1].toInt(), server[2]) }

    @After fun close() = scope.cancel()

    private suspend fun open(command: String?, trusted: String? = File(folder, "trusted").takeIf { it.exists() }?.readText()) =
        SshShell.open(address(), key, setOfNotNull(trusted), command, cols = 60, rows = 40)

    private inner class Shown(val shell: SshShell) {
        val typed = Channel<ByteArray>(Channel.UNLIMITED)
        val bytes = ConcurrentLinkedQueue<Int>()
        val terminal: TerminalEmulator = TerminalEmulatorFactory.create(initialRows = 40, initialCols = 60, onKeyboardInput = { typed.trySend(it) })
        val reading: Job = scope.launch { for (chunk in shell.output) { bytes += chunk.size; terminal.writeInput(chunk) } }
        val writing: Job = scope.launch { for (data in typed) shell.type(data) }
        fun show() = screen.setContent { Terminal(terminal, Modifier.fillMaxSize(), keyboardEnabled = true, showSoftKeyboard = false, forcedSize = 40 to 60) }
        suspend fun until(link: String) = withTimeout(30_000) { while (terminal.getUrls().none { link in it.url }) delay(20) }
        fun say(text: String) = text.codePoints().forEach { terminal.dispatchCharacter(0, it) }
        suspend fun end() { shell.close(); reading.cancel(); writing.cancel() }
    }

    private fun picture(name: String) {
        screen.waitForIdle()
        File(folder, "$name.png").outputStream().use { screen.onRoot().captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 90, it) }
    }

    @Test fun a_theKeyIsMadeAndANewServerIsShown() = runBlocking {
        address(); key.forget()
        val line = key.line("OpenRho phone")
        assertTrue(line, Regex("ecdsa-sha2-nistp256 AAAAE2VjZHNh[A-Za-z0-9+/=]+ OpenRho phone").matches(line))
        assertEquals("the same key is given again", line, PhoneKey("terminal.test").line("OpenRho phone"))
        File(folder, "line").writeText(line)
        val first = open("true", trusted = null)
        assertTrue("$first", first is SshOpened.NewServer)
        File(folder, "trusted").writeText((first as SshOpened.NewServer).fingerprint)
    }

    @Test fun b_theServerDoesNotKnowThisKey() = runBlocking {
        address(); val other = PhoneKey("terminal.test.other")
        val opened = SshShell.open(address(), other, setOf(File(folder, "trusted").readText()), "true", 60, 40)
        other.forget()
        assertEquals(SshOpened.KeyNotThere, opened)
    }

    @Test fun c_aChangedServerIsAHardStop() = runBlocking {
        val opened = open("true", trusted = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        assertTrue("$opened", opened is SshOpened.ChangedServer)
    }

    @Test fun d_typedInTmuxAndStillThereAfterTheLineIsCut() = runBlocking {
        val one = Shown((open("tmux new-session -A -s phone") as SshOpened.Shell).shell); one.show()
        one.say("echo https://first.example/\$((40+2))"); one.terminal.dispatchKey(0, ENTER); one.until("first.example/42")
        one.terminal.pasteText("printf '\\360\\237\\220\\273 h\\303\\251llo \\344\\275\\240\\345\\245\\275 \\033[1;32mgreen\\033[0m https://colours.example\\n'"); one.terminal.dispatchKey(0, ENTER)
        one.until("colours.example"); picture("d1-typed"); one.end()
        val again = Shown((open("tmux new-session -A -s phone") as SshOpened.Shell).shell)
        again.until("first.example/42"); again.end()
    }

    @Test fun e_tenThousandLines() = runBlocking {
        val started = SystemClock.elapsedRealtime()
        val shown = Shown((open("seq -f 'line %g of ten thousand, a bit longer than a phone is wide' 1 10000; echo https://end.example; sleep 20") as SshOpened.Shell).shell); shown.show()
        val opened = SystemClock.elapsedRealtime(); shown.until("end.example"); val done = SystemClock.elapsedRealtime()
        picture("e-ten-thousand")
        val said = "opened after ${opened - started} ms, 10,000 lines (${shown.bytes.sum()} bytes) in ${done - opened} ms"
        Log.i("TERMINAL", said); File(folder, "times").writeText(said); shown.end()
    }

    @Test fun f_aFullScreenProgram() = runBlocking {
        val shown = Shown((open("tmux new-session -A -s vim 'TERM=screen-256color vim -u NONE -N'") as SshOpened.Shell).shell); shown.show(); delay(2_000)
        shown.say("ihello from the phone https://vim.example"); shown.until("vim.example"); picture("f-vim")
        shown.shell.resize(100, 30); delay(500); shown.terminal.resize(30, 100); shown.until("vim.example"); shown.end()
    }
}
