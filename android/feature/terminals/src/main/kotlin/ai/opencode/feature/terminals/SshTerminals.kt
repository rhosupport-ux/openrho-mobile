// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.shared
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.retry.TransportFailure
import ai.opencode.server.terminals.Terminal
import ai.opencode.server.terminals.TerminalEvent
import ai.opencode.server.terminals.TerminalList
import ai.opencode.server.terminals.TerminalOpening
import ai.opencode.server.terminals.TerminalSize
import ai.opencode.server.terminals.TerminalsClient
import ai.opencode.terminal.GivenKey
import ai.opencode.terminal.PhoneKey
import ai.opencode.terminal.SshLine
import ai.opencode.terminal.SshOpened
import ai.opencode.terminal.SshShell
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** The terminals of a computer: by OpenRho's own road, or by ssh to a machine without it. */
internal fun terminalsClient(server: OpenCodeServer): TerminalsClient =
    if (server.isOwnMachine) dependency(SshTerminals) else dependency(TerminalsClient)

/** The same questions as [TerminalsClient], put to a machine by ssh and its tmux. */
object SshTerminals : DependencyKey<TerminalsClient> {
    /** The reasons an [OpenCodeClientError] gives as `refusal`. Its message is the fingerprint, or the line for this phone's key. */
    const val NEW_SERVER = "ssh_new_server"
    const val CHANGED_SERVER = "ssh_changed_server"
    const val KEY_NOT_THERE = "ssh_key_not_there"

    override val liveValue: TerminalsClient by lazy { SshRoad(PhoneKey()).client }
    override val testValue: TerminalsClient get() = liveValue
}

private class SshRoad(private val phoneKey: PhoneKey) {
    private class Held(val lock: Mutex = Mutex(), var line: SshLine? = null, var leaving: Job? = null, var shells: Int = 0)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lines = ConcurrentHashMap<String, Held>()
    private val shells = ConcurrentHashMap<String, SshShell>()
    private val sizes = ConcurrentHashMap<String, TerminalSize>()

    val client = TerminalsClient(
        list = { server -> listing(ask(server, SshScripts.list)) },
        open = { server, _ ->
            opened(ask(server, SshScripts.newWindow)) ?: "shell:${UUID.randomUUID()}".let { Terminal(key = it, id = it, title = server.username + "@" + server.host) }
        },
        stream = ::stream,
        type = { _, _, viewer, _, data, _ -> reaching { (shells[viewer] ?: throw lost()).type(data) } },
        resize = { _, _, viewer, size ->
            sizes[viewer] = size
            shells[viewer]?.let { reaching { it.resize(size.cols, size.rows) } }
        },
        stop = { _, _, _ -> },
    )

    private fun lost() = OpenCodeClientError.unreachable(TransportFailure.Interrupted)

    private suspend fun <T> reaching(action: suspend () -> T): T = try {
        withContext(Dispatchers.IO) { action() }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (error: OpenCodeClientError) {
        throw error
    } catch (_: Exception) {
        throw lost()
    }

    /** One line for all of a machine's terminals, kept a while after the last question. */
    private suspend fun line(server: OpenCodeServer): SshLine {
        val id = server.persistenceID
        // Looked up each time: a machine taken away or never trusted gets nothing.
        val machine = shared(TerminalsSharedKeys.ownMachines).value.firstOrNull { it.id == id } ?: throw OpenCodeClientError("", 409, refusal = "terminal_gone")
        val held = lines.getOrPut(id) { Held() }
        return held.lock.withLock {
            leaveLater(held)
            held.line?.takeIf { it.isUp }?.let { return@withLock it }
            held.line?.close()
            held.line = null
            val key = shared(TerminalsSharedKeys.givenKeys).value[id]?.let { text -> GivenKey.read(text, onRefused = { null }) { it } } ?: phoneKey
            when (val opened = SshLine.open(machine.address, key, machine.fingerprints)) {
                is SshOpened.Line -> opened.line.also { held.line = it }
                is SshOpened.NewServer -> throw OpenCodeClientError(opened.fingerprint, 403, refusal = SshTerminals.NEW_SERVER)
                is SshOpened.ChangedServer -> throw OpenCodeClientError(opened.fingerprint, 403, refusal = SshTerminals.CHANGED_SERVER)
                SshOpened.KeyNotThere -> throw OpenCodeClientError(key.line("openrho-phone"), 403, refusal = SshTerminals.KEY_NOT_THERE)
                is SshOpened.Shell, is SshOpened.Unreachable -> throw lost()
            }
        }
    }

    /** Called with [Held.lock] held. */
    private fun leaveLater(held: Held) {
        held.leaving?.cancel()
        held.leaving = scope.launch {
            delay(KEPT)
            held.lock.withLock {
                if (held.shells == 0) {
                    held.line?.close()
                    held.line = null
                }
            }
        }
    }

    private suspend fun shells(server: OpenCodeServer, more: Int) = lines[server.persistenceID]?.let { held ->
        held.lock.withLock {
            held.shells += more
            leaveLater(held)
        }
    }

    private suspend fun ask(server: OpenCodeServer, script: String): String = reaching {
        val line = line(server)
        line.run(SshScripts.command(script)) ?: run {
            // A line that takes no more questions is as good as broken.
            line.close()
            throw lost()
        }
    }

    private fun stream(server: OpenCodeServer, id: String, viewer: String, after: Long?): Flow<TerminalEvent> = flow {
        val window = id.takeIf { it.startsWith("tmux:") }?.substringAfterLast(':')
        val size = sizes[viewer] ?: TerminalSize(80, 24)
        // A plain shell ended with the line it ran on.
        if (window == null && after != null) throw OpenCodeClientError("", 409, refusal = "terminal_gone")
        val shell = reaching { line(server).shell(window?.let { SshScripts.command(SshScripts.attach(it, viewer, size)) }, size.cols, size.rows) } ?: throw lost()
        shells[viewer] = shell
        shells(server, 1)
        val terminal = Terminal(key = id, id = id, cols = size.cols, rows = size.rows)
        var place = after ?: 0
        try {
            emit(TerminalEvent.Opened(terminal))
            // tmux draws everything anew.
            if (after != null) emit(TerminalEvent.Screen(place, size, ByteArray(0), isNewSize = false))
            for (chunk in shell.output) {
                place += chunk.size
                emit(TerminalEvent.Output(place, chunk))
            }
            when (val code = shell.exitCode()) {
                null -> throw lost()
                SshScripts.GONE -> throw OpenCodeClientError("", 409, refusal = "terminal_gone")
                else -> emit(TerminalEvent.Ended(terminal.copy(exitCode = code)))
            }
        } finally {
            shells.remove(viewer, shell)
            withContext(NonCancellable) {
                runCatching { shell.close() }
                shells(server, -1)
            }
        }
    }.flowOn(Dispatchers.IO)

    private companion object {
        val KEPT = 2.minutes
    }
}

/** Nothing of the machine is changed by them: a view is a tmux session of its own that goes when it is left. */
internal object SshScripts {
    /** The attach script's own exit code: the window is not there. */
    const val GONE = 44
    private const val VIEW = "openrho-view-"
    private const val TAB = "\t"
    private const val START = "\u001e"
    private const val NOW = "\u001d"
    private const val FIELDS =
        "#{window_id}$TAB#{session_name}$TAB#{window_name}$TAB#{window_index}$TAB#{pane_current_command}$TAB#{pane_current_path}$TAB#{window_bell_flag}$TAB#{window_activity}$TAB#{pane_dead}"

    /** tmux may stand where only a login shell looks. */
    private const val PATHS = "PATH=\"\$PATH:/opt/homebrew/bin:/usr/local/bin:/home/linuxbrew/.linuxbrew/bin:\$HOME/.local/bin\"; "

    /** Whatever shell the person uses there, these words are for sh. */
    fun command(script: String): String = "sh -c " + quoted(PATHS + script)

    fun quoted(text: String): String = "'" + text.replace("'", "'\\''") + "'"

    val list: String =
        "command -v tmux >/dev/null 2>&1 || { echo missing; exit 0; }; echo ready; " +
            "tmux -u list-windows -a -F '$FIELDS' 2>/dev/null | grep -v '$TAB$VIEW' | while IFS= read -r w; do printf '$START%s\\n' \"\$w\"; " +
            "tmux -u capture-pane -p -t \"\${w%%$TAB*}\" 2>/dev/null | awk '{ l[NR] = \$0; if (NF) n = NR } END { for (i = (n > 8 ? n - 7 : 1); i <= n; i++) print l[i] }'; done; " +
            "printf '$NOW'; date +%s"

    val newWindow: String =
        "command -v tmux >/dev/null 2>&1 || { echo missing; exit 0; }; echo ready; tmux -u new-session -d -P -F '$FIELDS'"

    /** [window] is tmux's own id (`@3`), which no other window ever gets. */
    fun attach(window: String, viewer: String, size: TerminalSize): String {
        require(WINDOW.matches(window)) { "not a window" }
        val view = VIEW + viewer.filter(Char::isLetterOrDigit).take(12)
        return "tmux list-sessions -F '#{session_name} #{session_attached}' 2>/dev/null | while read -r s a; do case \"\$s \$a\" in $VIEW*' 0') tmux kill-session -t \"=\$s\";; esac; done; " +
            // A view holds this one window, so it ends with it instead of sliding to the next.
            "tmux new-session -d -s $view -x ${size.cols} -y ${size.rows} 'sleep 9' 2>/dev/null && tmux set-option -t $view status off >/dev/null && " +
            "tmux link-window -k -s '$window' -t \"$view:\$(tmux display-message -p -t $view '#{window_index}')\" 2>/dev/null || { tmux kill-session -t $view 2>/dev/null; exit $GONE; }; " +
            "exec tmux -u attach-session -t $view \\; set-option destroy-unattached on"
    }

    private val WINDOW = Regex("@\\d+")

    fun terminals(said: String): List<Terminal> {
        val now = said.substringAfterLast(NOW, "").trim().toLongOrNull() ?: 0
        return said.substringBeforeLast(NOW).split(START).drop(1).mapNotNull { terminal(it.lines(), now) }.distinctBy { it.key.substringAfterLast(':') }
    }

    fun terminal(lines: List<String>, now: Long): Terminal? {
        val fields = lines.firstOrNull()?.split(TAB)?.takeIf { it.size == 9 } ?: return null
        val (id, session, window, index, program) = fields
        val (folder, bell, active, dead) = fields.drop(5)
        val activity = active.toLongOrNull() ?: 0
        val state = when {
            dead == "1" -> Terminal.State.Stopped
            bell == "1" -> Terminal.State.NeedsYou
            now - activity < 5 -> Terminal.State.Working
            else -> Terminal.State.Quiet
        }
        val key = "tmux:$session:$id"
        return Terminal(
            key = key, id = key, title = window, program = program, folder = folder, stateName = state.wire, stateAt = activity * 1000,
            lines = lines.drop(1), tmux = Terminal.TmuxWindow(session, window, index.toIntOrNull() ?: 0),
        )
    }
}

internal fun listing(said: String): TerminalList = when (said.lineSequence().first().trim()) {
    "ready" -> TerminalList("ready", SshScripts.terminals(said))
    "missing" -> TerminalList("missing")
    // Something at the door that is no shell.
    else -> throw OpenCodeClientError("", 500)
}

/** Null when there is no tmux there. */
internal fun opened(said: String): Terminal? {
    val lines = said.lines()
    if (lines.first().trim() == "missing") return null
    return lines.getOrNull(1)?.let { SshScripts.terminal(listOf(it), now = 0) } ?: throw OpenCodeClientError("", 500)
}
