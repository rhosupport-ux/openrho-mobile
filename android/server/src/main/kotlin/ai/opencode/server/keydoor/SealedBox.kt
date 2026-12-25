package ai.opencode.server.keydoor

import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * HPKE (RFC 9180), the one way OpenRho uses it: a single message in Auth mode with DHKEM(X25519, HKDF-SHA256),
 * HKDF-SHA256 and AES-128-GCM. Only the holder of the recipient's private key can open it, and it opens only as
 * sealed by the sender's. Android has X25519 since 13 (our minimum) but no public HPKE; the computer's half is
 * OpenRho's machine/hpke.ts, and both are checked against the same values (`key-door.json`).
 */
internal object SealedBox {
    class Sealed(val enc: ByteArray, val ciphertext: ByteArray)

    private val PKCS8 = hex("302e020100300506032b656e04220420")
    private val SPKI = hex("302a300506032b656e032100")
    private val BASE_POINT = ByteArray(32).also { it[0] = 9 }
    private val VERSION = "HPKE-v1".toByteArray()
    private val KEM = "KEM".toByteArray() + hex("0020")
    private val SUITE = "HPKE".toByteArray() + hex("002000010001")
    private val MODE_AUTH = hex("02")
    private val NONE = ByteArray(0)

    fun publicKey(privateKey: ByteArray): ByteArray = requireNotNull(sharedSecret(privateKey, BASE_POINT))

    /** Null for a key that can't be used: the wrong length, or of small order (RFC 9180, 7.1.4). */
    fun sharedSecret(privateKey: ByteArray, publicKey: ByteArray): ByteArray? {
        if (privateKey.size != 32 || publicKey.size != 32) return null
        val secret = try {
            val keys = KeyFactory.getInstance("XDH")
            KeyAgreement.getInstance("XDH").run {
                init(keys.generatePrivate(PKCS8EncodedKeySpec(PKCS8 + privateKey)))
                doPhase(keys.generatePublic(X509EncodedKeySpec(SPKI + publicKey)), true)
                generateSecret()
            }
        } catch (_: GeneralSecurityException) {
            return null
        } catch (_: IllegalStateException) {
            return null
        }
        return secret.takeIf { it.any { byte -> byte != 0.toByte() } }
    }

    /** [once] is a fresh private key for this one message: using it twice breaks the seal. */
    fun seal(sender: ByteArray, recipient: ByteArray, once: ByteArray, info: ByteArray, aad: ByteArray, plaintext: ByteArray): Sealed? {
        val first = sharedSecret(once, recipient) ?: return null
        val second = sharedSecret(sender, recipient) ?: return null
        val enc = publicKey(once)
        val shared = expand(KEM, extract(KEM, NONE, "eae_prk", first + second), "shared_secret", enc + recipient + publicKey(sender), 32)
        val context = MODE_AUTH + extract(SUITE, NONE, "psk_id_hash", NONE) + extract(SUITE, NONE, "info_hash", info)
        val secret = extract(SUITE, shared, "secret", NONE)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.ENCRYPT_MODE,
            SecretKeySpec(expand(SUITE, secret, "key", context, 16), "AES"),
            GCMParameterSpec(128, expand(SUITE, secret, "base_nonce", context, 12)),
        )
        cipher.updateAAD(aad)
        return Sealed(enc, cipher.doFinal(plaintext))
    }

    fun hmac(key: ByteArray, vararg parts: ByteArray): ByteArray = Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(key, "HmacSHA256"))
        parts.forEach(::update)
        doFinal()
    }

    // An empty salt and one of 32 zero bytes are the same HMAC key.
    private fun extract(suite: ByteArray, salt: ByteArray, label: String, input: ByteArray) =
        hmac(salt.ifEmpty { ByteArray(32) }, VERSION, suite, label.toByteArray(), input)

    /** One HKDF block, 32 bytes, is the most this suite asks for. */
    private fun expand(suite: ByteArray, key: ByteArray, label: String, info: ByteArray, length: Int) =
        hmac(key, byteArrayOf(0, length.toByte()), VERSION, suite, label.toByteArray(), info, byteArrayOf(1)).copyOf(length)

    private fun ByteArray.ifEmpty(other: () -> ByteArray) = if (isEmpty()) other() else this
    private fun hex(text: String) = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
}
