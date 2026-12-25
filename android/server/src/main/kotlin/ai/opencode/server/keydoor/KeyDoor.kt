package ai.opencode.server.keydoor

import ai.opencode.server.internal.WireJson
import kotlinx.serialization.Serializable
import java.math.BigInteger
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

/**
 * This phone's own key for the key door, and the public keys of the computers it was let in to. The private key never
 * leaves the phone: kept in the keychain (`ServerSharedKeys.keyDoor`), never in a log.
 */
@Serializable
data class KeyDoorKeys(val privateKey: String, val computers: List<String> = emptyList()) {
    val publicKey: String get() = KeyDoor.encode(SealedBox.publicKey(KeyDoor.must32(privateKey)))
    override fun toString() = "KeyDoorKeys(computers=${computers.size})"

    companion object {
        fun fresh() = KeyDoorKeys(KeyDoor.random32())
    }
}

/**
 * The phone's half of the key door (the computer's: OpenRho packages/core/src/rho/key-door.ts): how this phone adds an
 * API key to a computer, or picks which one it uses, through a relay that must be able to do neither.
 *
 * The first time, each side has to know the other without believing the relay. A QR code on the computer's screen does
 * it ([scanned], then [Hello.proof] and the computer's own proof). Without a camera the phone shows six digits, which
 * the person types on the computer, and the computer then shows four, which the person types here. Only after that is
 * the computer's key kept ([Opening.keep]); a relay that says "you are in" counts for nothing.
 */
object KeyDoor {
    private val INFO = "OpenRho key door v1".toByteArray()
    private val COMMIT = "OpenRho key door commitment v1".toByteArray()
    private val DIGITS = "OpenRho key door digits v1".toByteArray()
    private val ANSWER = "OpenRho key door answer v1".toByteArray()
    private val SCAN = "OpenRho key door scan v1".toByteArray()
    private val SCAN_ANSWER = "OpenRho key door scan answer v1".toByteArray()
    private const val TRIES = 3

    /** The header a let-in phone sends its proof in: the sealed [Request.Ask] as base64url JSON. */
    const val ASK_HEADER = "x-openrho-ask"

    @Serializable data class Commitment(val commitment: String)
    @Serializable data class Hello(val phoneKey: String, val phoneNonce: String, val name: String, val proof: String? = null)
    @Serializable data class Reveal(val computerKey: String, val computerNonce: String, val proof: String? = null)
    /** What to seal to: the computer's key, this run of its door, and its clock. */
    @Serializable data class Lock(val computerKey: String, val door: String, val at: Long)
    @Serializable data class Box(
        val phoneKey: String,
        val door: String,
        val at: Long,
        val action: String,
        val provider: String,
        val enc: String,
        val data: String,
    ) {
        val header: String get() = encode(WireJson.encodeToString(serializer(), this).toByteArray())
    }

    /** The providers the door takes a key for. */
    enum class Provider(val id: String) { OpenAI("openai"), Google("google") }

    sealed interface Request {
        /** The API key itself: never in a log. */
        class Add(val provider: Provider, val key: String) : Request
        class Pick(val provider: Provider, val credentialID: String) : Request
        /** Proof that this phone makes one exact request. */
        class Ask(val method: String, val address: String, val body: ByteArray) : Request
    }

    /** What the computer's QR code says. */
    class Scanned(val computerKey: String, internal val secret: String)

    /**
     * Only for text from the phone's own scanner, never for a link the phone was asked to open: a link somebody sent
     * could name another computer.
     */
    fun scanned(text: String): Scanned? {
        val (key, secret) = LINK.matchEntire(text)?.destructured ?: return null
        return if (decode32(key) != null && decode32(secret) != null) Scanned(key, secret) else null
    }

    /** One first meeting with a computer, on this phone's side. */
    class Opening internal constructor(private val keys: KeyDoorKeys, name: String, private val code: Scanned?) {
        val hello: Hello = Hello(keys.publicKey, random32(), name).let {
            if (code == null) it else it.copy(proof = scanProof(code, it))
        }
        private var answer: String? = null
        private var computerKey: String? = null
        private var tries = 0

        /** The keys to save, or null when the computer that answered isn't the one whose screen was read. */
        fun provenBy(reveal: Reveal): KeyDoorKeys? {
            val code = code ?: return null
            val expected = scanAnswer(code, hello)
            if (reveal.proof == null || !same(reveal.proof, expected)) return null
            return keep(code.computerKey)
        }

        /** The six digits to show; null when the computer's values aren't the ones it was bound to. */
        fun digits(commitment: Commitment, reveal: Reveal): String? {
            if (decode32(reveal.computerKey) == null || decode32(reveal.computerNonce) == null) return null
            if (!same(commit(reveal.computerKey, reveal.computerNonce), commitment.commitment)) return null
            computerKey = reveal.computerKey
            answer = answer(reveal, hello)
            return digits(reveal, hello)
        }

        /** The four digits the computer shows. The third wrong try throws everything away: start again. */
        fun typed(text: String): Typed {
            val expected = answer
            val computer = computerKey
            if (expected == null || computer == null) return Typed.Over
            if (same(text, expected)) {
                forget()
                return Typed.Kept(keep(computer))
            }
            tries += 1
            if (tries < TRIES) return Typed.Wrong(TRIES - tries)
            forget()
            return Typed.Over
        }

        private fun forget() {
            answer = null
            computerKey = null
        }

        private fun keep(computer: String) = keys.copy(computers = (keys.computers - computer) + computer)
    }

    sealed interface Typed {
        data class Kept(val keys: KeyDoorKeys) : Typed
        data class Wrong(val left: Int) : Typed
        data object Over : Typed
    }

    /** Seals [request] for the computer behind [lock]; null when this phone doesn't know that computer. */
    fun seal(keys: KeyDoorKeys, lock: Lock, request: Request): Box? =
        if (lock.computerKey in keys.computers) seal(keys, lock, request, random32()) else null

    internal fun seal(keys: KeyDoorKeys, lock: Lock, request: Request, once: String): Box? {
        val (action, provider, text) = when (request) {
            is Request.Add -> Triple("add", request.provider.id, request.key)
            is Request.Pick -> Triple("pick", request.provider.id, request.credentialID)
            is Request.Ask -> Triple("ask", "", asked(request.method, request.address, request.body))
        }
        val phoneKey = keys.publicKey
        val sealed = SealedBox.seal(
            sender = must32(keys.privateKey),
            recipient = decode32(lock.computerKey) ?: return null,
            once = must32(once),
            info = INFO,
            aad = listOf(lock.door, lock.at, action, provider, phoneKey).joinToString("\n").toByteArray(),
            plaintext = text.toByteArray(),
        ) ?: return null
        return Box(phoneKey, lock.door, lock.at, action, provider, encode(sealed.enc), encode(sealed.ciphertext))
    }

    /**
     * The one id under which a computer that let this phone in sends it notices: worked out from both keys, so a phone
     * from away can name no other phone's, and each computer has its own (the computer's: `pushID`).
     */
    internal fun pushID(phoneKey: String, computerKey: String): String {
        val hex = sha256("OpenRho push id v1\n$phoneKey\n$computerKey".toByteArray()).take(16).joinToString("") { "%02x".format(it) }
        return listOf(0..7, 8..11, 12..15, 16..19, 20..31).joinToString("-") { hex.substring(it) }
    }

    internal fun asked(method: String, address: String, body: ByteArray) = "$method $address\n${encode(sha256(body))}"

    internal fun commit(computerKey: String, computerNonce: String) =
        encode(sha256(COMMIT, must32(computerKey), must32(computerNonce)))

    internal fun digits(reveal: Reveal, hello: Hello) = number(DIGITS, 6, reveal, hello)
    internal fun answer(reveal: Reveal, hello: Hello) = number(ANSWER, 4, reveal, hello)

    /** Digits both sides work out. Every part has a fixed length, so no two sets of values read the same. */
    private fun number(label: ByteArray, length: Int, reveal: Reveal, hello: Hello): String {
        val hash = sha256(label, must32(reveal.computerKey), must32(reveal.computerNonce), must32(hello.phoneKey), must32(hello.phoneNonce))
        return BigInteger(1, hash.copyOf(8)).mod(BigInteger.TEN.pow(length)).toString().padStart(length, '0')
    }

    /** This phone read the computer's screen. */
    internal fun scanProof(code: Scanned, hello: Hello) = scanMac(SCAN, code, hello)
    /** And this is the computer whose screen it read, which has let it in. */
    internal fun scanAnswer(code: Scanned, hello: Hello) = scanMac(SCAN_ANSWER, code, hello)

    private fun scanMac(label: ByteArray, code: Scanned, hello: Hello) = encode(
        SealedBox.hmac(
            must32(code.secret), label, must32(code.computerKey), must32(hello.phoneKey), must32(hello.phoneNonce),
            sha256(hello.name.toByteArray()),
        ),
    )

    private val LINK = Regex("openrho://door\\?k=([A-Za-z0-9_-]{43})&s=([A-Za-z0-9_-]{43})")

    internal fun encode(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

    /** Exactly 32 bytes in their one base64url spelling, or null. */
    internal fun decode32(text: String): ByteArray? {
        if (text.length != 43) return null
        val bytes = try { Base64.getUrlDecoder().decode(text) } catch (_: IllegalArgumentException) { return null }
        return bytes.takeIf { it.size == 32 && encode(it) == text }
    }

    internal fun must32(text: String): ByteArray = requireNotNull(decode32(text)) { "Expected 32 bytes in base64url" }
    internal fun random32(): String = encode(ByteArray(32).also(SecureRandom()::nextBytes))
    private fun sha256(vararg parts: ByteArray): ByteArray =
        MessageDigest.getInstance("SHA-256").run { parts.forEach(::update); digest() }
    private fun same(one: String, other: String) = MessageDigest.isEqual(one.toByteArray(), other.toByteArray())
}
