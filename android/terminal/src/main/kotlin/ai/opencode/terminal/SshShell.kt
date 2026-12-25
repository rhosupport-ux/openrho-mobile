package ai.opencode.terminal

import java.io.ByteArrayOutputStream
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.connectbot.sshlib.AuthResult
import org.connectbot.sshlib.ConnectResult
import org.connectbot.sshlib.HostKeyVerifier
import org.connectbot.sshlib.KeyFingerprint
import org.connectbot.sshlib.PublicKey
import org.connectbot.sshlib.SessionExit
import org.connectbot.sshlib.SshClient
import org.connectbot.sshlib.SshClientConfig
import org.connectbot.sshlib.SshSession

data class SshAddress(val host: String, val port: Int = 22, val user: String)

sealed class SshOpened {
    data class Line(val line: SshLine) : SshOpened()
    data class Shell(val shell: SshShell) : SshOpened()
    /** Never seen before: the person compares [fingerprint] and says yes, then it opens with it. */
    data class NewServer(val fingerprint: String) : SshOpened()
    /** Another key than the one the person said yes to. Nothing was sent, and there is no way past it here. */
    data class ChangedServer(val fingerprint: String) : SshOpened()
    /** The server doesn't know this phone's key. */
    data object KeyNotThere : SshOpened()
    data class Unreachable(val cause: Throwable?) : SshOpened()
}

/** One terminal on a server, over ssh. It ends with [close]; what runs in tmux there goes on. */
class SshShell internal constructor(private val session: SshSession, private val onClose: suspend () -> Unit = {}) {
    val output: ReceiveChannel<ByteArray> get() = session.stdout

    suspend fun type(data: ByteArray) = session.write(data)

    suspend fun resize(cols: Int, rows: Int) = session.resizeTerminal(cols, rows, 0, 0)

    /** After [output] has ended: null when the line broke before the program did. */
    suspend fun exitCode(): Int? = (withTimeoutOrNull(2.seconds) { session.exitInfo.await() } as? SessionExit.Status)?.code?.toInt()

    suspend fun close() {
        session.close()
        onClose()
    }

    companion object {
        /** One terminal with a connection of its own. [command] null is the person's own shell. */
        suspend fun open(address: SshAddress, key: PhoneKey, trusted: String?, command: String?, cols: Int, rows: Int): SshOpened =
            when (val opened = SshLine.open(address, key, trusted)) {
                is SshOpened.Line -> opened.line.shell(command, cols, rows, onClose = opened.line::close)?.let(SshOpened::Shell)
                    ?: SshOpened.Unreachable(null).also { opened.line.close() }
                else -> opened
            }
    }
}

/** A connection to one server, signed in with the phone's key, for any number of terminals. */
class SshLine private constructor(private val client: SshClient) {
    private val broken = CompletableDeferred<Unit>()
    private val watching = CoroutineScope(Dispatchers.IO)

    init {
        watching.launch {
            client.disconnectedFlow.first()
            broken.complete(Unit)
        }
    }

    val isUp: Boolean get() = !broken.isCompleted && client.isAuthenticated

    /** What [command] says; null when it could not be asked. */
    suspend fun run(command: String): String? {
        val session = client.openSession() ?: return null
        try {
            if (!session.requestExec(command)) return null
            val said = ByteArrayOutputStream()
            for (chunk in session.stdout) said.write(chunk)
            return said.toString(Charsets.UTF_8.name())
        } finally {
            session.close()
        }
    }

    suspend fun shell(command: String?, cols: Int, rows: Int, onClose: suspend () -> Unit = {}): SshShell? {
        val session = client.openSession() ?: return null
        val started = session.requestPty("xterm-256color", cols, rows) &&
            (if (command == null) session.requestShell() else session.requestExec(command))
        if (!started) session.close()
        return if (started) SshShell(session, onClose) else null
    }

    suspend fun close() {
        broken.complete(Unit)
        watching.cancel()
        client.disconnect()
    }

    companion object {
        /** [SshOpened.Line], or why not. */
        suspend fun open(address: SshAddress, key: PhoneKey, trusted: String?): SshOpened {
            var seen: String? = null
            val client = SshClient(
                SshClientConfig {
                    host = address.host
                    port = address.port
                    keepAliveIntervalMs = 15_000
                    // One question after the other goes over the same line.
                    autoDisconnectOnLastChannelClose = false
                    hostKeyVerifier = object : HostKeyVerifier {
                        override suspend fun verify(key: PublicKey): Boolean {
                            seen = KeyFingerprint.sha256(key.encoded)
                            return seen == trusted
                        }
                    }
                },
            )
            when (val connected = client.connect()) {
                ConnectResult.Success -> Unit
                is ConnectResult.HostKeyRejected -> {
                    val fingerprint = seen ?: KeyFingerprint.sha256(connected.key.encoded)
                    return if (trusted == null) SshOpened.NewServer(fingerprint) else SshOpened.ChangedServer(fingerprint)
                }
                is ConnectResult.TransportError -> return SshOpened.Unreachable(connected.cause)
                is ConnectResult.ProtocolError -> return SshOpened.Unreachable(connected.cause ?: IllegalStateException(connected.message))
                is ConnectResult.AlgorithmMismatch -> return SshOpened.Unreachable(IllegalStateException(connected.message))
            }
            return when (val signedIn = client.authenticate(address.user, key.handler)) {
                AuthResult.Success -> SshOpened.Line(SshLine(client))
                is AuthResult.Failure -> SshOpened.KeyNotThere.also { client.disconnect() }
                is AuthResult.Error -> SshOpened.Unreachable(signedIn.cause ?: IllegalStateException(signedIn.message)).also { client.disconnect() }
            }
        }
    }
}
