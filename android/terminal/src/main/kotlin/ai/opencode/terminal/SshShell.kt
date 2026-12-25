package ai.opencode.terminal

import kotlinx.coroutines.channels.ReceiveChannel
import org.connectbot.sshlib.AuthResult
import org.connectbot.sshlib.ConnectResult
import org.connectbot.sshlib.HostKeyVerifier
import org.connectbot.sshlib.KeyFingerprint
import org.connectbot.sshlib.PublicKey
import org.connectbot.sshlib.SshClient
import org.connectbot.sshlib.SshClientConfig
import org.connectbot.sshlib.SshSession

data class SshAddress(val host: String, val port: Int = 22, val user: String)

sealed class SshOpened {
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
class SshShell private constructor(private val client: SshClient, private val session: SshSession) {
    val output: ReceiveChannel<ByteArray> get() = session.stdout

    suspend fun type(data: ByteArray) = session.write(data)

    suspend fun resize(cols: Int, rows: Int) = session.resizeTerminal(cols, rows, 0, 0)

    suspend fun close() {
        session.close()
        client.disconnect()
    }

    companion object {
        /** [command] null is the person's own shell. */
        suspend fun open(address: SshAddress, key: PhoneKey, trusted: String?, command: String?, cols: Int, rows: Int): SshOpened {
            var seen: String? = null
            val client = SshClient(
                SshClientConfig {
                    host = address.host
                    port = address.port
                    keepAliveIntervalMs = 30_000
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
            when (val signedIn = client.authenticate(address.user, key.handler)) {
                AuthResult.Success -> Unit
                is AuthResult.Failure -> return SshOpened.KeyNotThere.also { client.disconnect() }
                is AuthResult.Error -> return SshOpened.Unreachable(signedIn.cause ?: IllegalStateException(signedIn.message)).also { client.disconnect() }
            }
            val session = client.openSession()
            val started = session != null && session.requestPty("xterm-256color", cols, rows) &&
                (if (command == null) session.requestShell() else session.requestExec(command))
            if (!started) return SshOpened.Unreachable(null).also { client.disconnect() }
            return SshOpened.Shell(SshShell(client, session))
        }
    }
}
