// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.server.OpenCodeServer
import ai.opencode.server.rhobear.RhobearServer
import ai.opencode.terminal.SshAddress
import kotlinx.serialization.Serializable

/** A machine of the person's own without OpenRho: this phone goes to it by ssh, with a key of its own and never a password. */
@Serializable
data class OwnMachine(
    val name: String,
    val host: String,
    val port: Int = 22,
    val user: String,
    /** The fingerprint the person said yes to. Any other one is a hard stop. */
    val trusted: String? = null,
    /** Bought with the person's account, by its ID there: it comes and goes with the account. */
    val boughtID: String? = null,
    /** What the account knows of a bought one's fingerprints. */
    val hostKeys: List<String> = emptyList(),
) {
    /** The account's word goes before the person's: a server set up anew has new keys there. */
    val fingerprints: Set<String> get() = hostKeys.toSet().ifEmpty { setOfNotNull(trusted) }

    val address: SshAddress get() = SshAddress(host, port, user)

    /** Stands on the page as any computer does. It is saved nowhere else and never spoken to over HTTP. */
    val server: OpenCodeServer
        get() = OpenCodeServer(url = "$SCHEME${if (':' in host) "[$host]" else host}:$port", username = user, password = "", name = name)

    val id: String get() = server.persistenceID

    companion object {
        internal const val SCHEME = "ssh://"

        /** `shop`, `shop:2222`, `me@shop` or `[fd7a::1]:2222`; null when it can't be an address. */
        fun of(name: String, address: String, user: String): OwnMachine? {
            val text = address.trim().removePrefix(SCHEME)
            val match = ADDRESS.matchEntire(text) ?: return null
            val (before, bracketed, plain, port) = match.destructured
            val who = before.ifEmpty { user.trim() }
            val number = if (port.isEmpty()) 22 else port.toIntOrNull()?.takeIf { it in 1..65535 } ?: return null
            if (!USER.matches(who)) return null
            val host = bracketed.ifEmpty { plain }
            return OwnMachine(name.trim().ifEmpty { host }, host, number, who)
        }

        /** Null while it can't be reached by ssh. */
        fun of(server: RhobearServer): OwnMachine? {
            val host = server.host ?: return null
            return of(server.name.orEmpty(), (if (':' in host) "[$host]" else host) + ":${server.port}", server.user.orEmpty())
                ?.copy(boughtID = server.id, hostKeys = server.hostKeys.filter { it.startsWith("SHA256:") })
        }

        private val ADDRESS = Regex("""(?:([^@\s]+)@)?(?:\[([0-9A-Fa-f:.%a-z]+)]|([A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9])?|[0-9A-Fa-f]*:[0-9A-Fa-f:]*:[0-9A-Fa-f:.]*))(?::(\d{1,5}))?""")
        private val USER = Regex("""[A-Za-z0-9._][A-Za-z0-9._\\-]*""")
    }
}

/** A private key the person brought along. It prints as nothing, so no log can hold it. */
data class BroughtKey(val text: String) {
    override fun toString() = "BroughtKey"
}

val OpenCodeServer.isOwnMachine: Boolean get() = url.startsWith(OwnMachine.SCHEME)

/** The whole line for a shell on the machine: it adds this phone's key and leaves the others alone. */
internal fun lineToPaste(key: String): String =
    "mkdir -p ~/.ssh && chmod 700 ~/.ssh && printf '\\n%s\\n' '$key' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
