package ai.opencode.server.keydoor

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.sharing.shared
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.live.encodedBody
import ai.opencode.server.live.perform
import ai.opencode.server.live.request
import ai.opencode.server.retry.RequestIdempotency
import okhttp3.HttpUrl
import java.util.concurrent.ConcurrentHashMap
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource

/** Why the key door did nothing, each with its own next step for the person. The key itself is never in here. */
class KeyDoorError(val reason: Reason) : Exception(reason.name) {
    enum class Reason {
        /** OpenRho on the computer predates the door. */
        Unsupported,
        /** Nobody opened it on the computer, its time is over, or another phone took the place. */
        Closed,
        /** Whoever answered is not the computer it claimed to be. */
        NotThatComputer,
        /** The computer doesn't have this phone on its list, or has a new key since. */
        NotLetIn,
        KeyGone,
        KeyFormat,
        /** The computer couldn't save it, or takes no key for this provider. */
        KeyRefused,
    }
}

/** The key door over the network. Errors are [KeyDoorError], or [OpenCodeClientError] when the computer didn't answer. */
class KeyDoorClient(
    /** Shows the person six digits to type on the computer. Save nothing until [KeyDoor.Opening.typed] says so. */
    val meet: suspend (server: OpenCodeServer, name: String) -> Meeting,
    /** Lets this phone in with the code its own scanner read. Save the keys that come back. */
    val scan: suspend (server: OpenCodeServer, code: KeyDoor.Scanned, name: String) -> KeyDoorKeys,
    /** Adds a key or picks one, sealed with the saved keys. */
    val send: suspend (server: OpenCodeServer, request: KeyDoor.Request) -> Unit,
    /** Right after the keys are saved: the computer then shows that this phone is in. */
    val arrive: suspend (server: OpenCodeServer) -> Unit,
    /** The id this phone's notices have at that computer ([KeyDoor.pushID]); null where it isn't let in, or no answer came. */
    val pushID: suspend (server: OpenCodeServer) -> String? = { null },
) {
    class Meeting(val opening: KeyDoor.Opening, val digits: String)

    companion object Key : DependencyKey<KeyDoorClient> {
        override val liveValue = KeyDoorClient(meet = ::meetComputer, scan = ::scanComputer, send = ::sendSealed, arrive = ::arriveAt, pushID = ::pushIDAt)
        override val testValue: KeyDoorClient get() = liveValue
    }
}

private const val DOOR = "/api/experimental/key-door"
private val savedKeys: KeyDoorKeys? get() = shared(ServerSharedKeys.keyDoor).value

private suspend fun meetComputer(server: OpenCodeServer, name: String): KeyDoorClient.Meeting {
    val opening = KeyDoor.Opening(savedKeys ?: KeyDoorKeys.fresh(), name, null)
    val commitment = door(closed = KeyDoorError.Reason.Closed) {
        request<KeyDoor.Commitment>("$DOOR/start", method = "POST", idempotency = RequestIdempotency.Idempotent, server = server)
    }
    val digits = opening.digits(commitment, offer(server, opening)) ?: throw KeyDoorError(KeyDoorError.Reason.NotThatComputer)
    return KeyDoorClient.Meeting(opening, digits)
}

private suspend fun scanComputer(server: OpenCodeServer, code: KeyDoor.Scanned, name: String): KeyDoorKeys {
    val opening = KeyDoor.Opening(savedKeys ?: KeyDoorKeys.fresh(), name, code)
    return opening.provenBy(offer(server, opening)) ?: throw KeyDoorError(KeyDoorError.Reason.NotThatComputer)
}

/** Taken once: never sent again when the answer is lost. */
private suspend fun offer(server: OpenCodeServer, opening: KeyDoor.Opening): KeyDoor.Reveal = door(closed = KeyDoorError.Reason.Closed) {
    request("$DOOR/offer", method = "POST", body = encodedBody(opening.hello), idempotency = RequestIdempotency.Unsafe, server = server)
}

private suspend fun sendSealed(server: OpenCodeServer, request: KeyDoor.Request) {
    val keys = savedKeys ?: throw KeyDoorError(KeyDoorError.Reason.NotLetIn)
    door(closed = KeyDoorError.Reason.NotLetIn) {
        // A lock from before OpenRho restarted no longer fits, so a sealed key always gets a new one.
        val box = KeyDoor.seal(keys, KeyDoorLocks.read(server), request) ?: throw KeyDoorError(KeyDoorError.Reason.NotLetIn)
        perform("$DOOR/send", method = "POST", body = encodedBody(box), timeout = 30.seconds, idempotency = RequestIdempotency.Unsafe, server = server)
    }
}

/**
 * Its answer says the computer lists this phone, no more: through the relay it is no proof of which computer it was.
 * That was settled before, by the computer's proof or its four digits.
 */
private suspend fun arriveAt(server: OpenCodeServer) = sendSealed(server, KeyDoor.Request.Ask("POST", "$DOOR/send", ByteArray(0)))

/** Asked anew each time: a computer with a new password has a new key. */
private suspend fun pushIDAt(server: OpenCodeServer): String? {
    val keys = savedKeys ?: return null
    val lock = try { KeyDoorLocks.read(server) } catch (_: OpenCodeClientError) { return null }
    return if (lock.computerKey in keys.computers) KeyDoor.pushID(keys.publicKey, lock.computerKey) else null
}

private suspend fun <T> door(closed: KeyDoorError.Reason, work: suspend () -> T): T = try {
    work()
} catch (error: OpenCodeClientError) {
    throw when (error.refusal) {
        "key_gone" -> KeyDoorError(KeyDoorError.Reason.KeyGone)
        "key_format" -> KeyDoorError(KeyDoorError.Reason.KeyFormat)
        "key_refused", "provider_unknown" -> KeyDoorError(KeyDoorError.Reason.KeyRefused)
        "ForbiddenError" -> KeyDoorError(closed)
        "machine_scope" -> KeyDoorError(KeyDoorError.Reason.Unsupported)
        else -> if (error.statusCode == 404) KeyDoorError(KeyDoorError.Reason.Unsupported) else error
    }
}

/** What each computer said to seal to, for a short while. */
private object KeyDoorLocks {
    private val known = ConcurrentHashMap<String, Pair<KeyDoor.Lock, TimeMark>>()
    private val fresh = 2.minutes

    suspend fun read(server: OpenCodeServer): KeyDoor.Lock {
        val lock = request<KeyDoor.Lock>("$DOOR/lock", server = server)
        known[server.persistenceID] = lock to TimeSource.Monotonic.markNow()
        return lock
    }

    suspend fun recent(server: OpenCodeServer): KeyDoor.Lock =
        known[server.persistenceID]?.takeIf { it.second.elapsedNow() < fresh }?.first ?: read(server)
}

/** What a signed-in computer answers from away only to a phone that was let in (OpenRho core/rho/remote-routes.ts). */
private val LET_IN_ONLY = listOf(
    Regex("GET /api/(integration|skill|mcp|vcs/pull-request|vcs/pushed|experimental/automation)"),
    Regex("POST /api/experimental/skill/[^/]+/turn"),
    Regex("POST /api/experimental/mcp/[^/]+/(connect|disconnect)"),
    Regex("PUT /api/experimental/mcp/[^/]+/may"),
    Regex("POST /api/experimental/automation/[^/]+/(pause|resume)"),
    Regex("DELETE /api/experimental/automation/[^/]+"),
    Regex("(PUT|DELETE) /api/experimental/push/device/[^/]+"),
)

/**
 * Sends a request with this phone's proof when it goes through the relay to one of those routes: each proof is for one
 * exact request and works once. Refused, it is made again with a new lock: the computer may have restarted.
 */
internal suspend fun <T> provingPhone(
    server: OpenCodeServer,
    method: String,
    path: String,
    url: HttpUrl,
    body: ByteArray?,
    send: suspend (proof: String?) -> T,
): T {
    val relayPath = server.relayPath
    val keys = savedKeys
    if (relayPath.isEmpty() || keys == null || LET_IN_ONLY.none { it.matches("$method $path") }) return send(null)
    val address = url.encodedPath.removePrefix(relayPath) + url.encodedQuery?.let { "?$it" }.orEmpty()
    val request = KeyDoor.Request.Ask(method, address, body ?: ByteArray(0))
    suspend fun proof(lock: suspend () -> KeyDoor.Lock): String? = try {
        KeyDoor.seal(keys, lock(), request)?.header
    } catch (error: OpenCodeClientError) {
        // No lock to be had: the request itself then says that the phone isn't let in.
        if (error.statusCode == 403) null else throw error
    }
    val first = proof { KeyDoorLocks.recent(server) }
    return try {
        send(first)
    } catch (error: OpenCodeClientError) {
        if (first == null || !error.isPhoneNotLetIn) throw error
        send(proof { KeyDoorLocks.read(server) })
    }
}
