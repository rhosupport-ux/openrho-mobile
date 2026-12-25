package ai.opencode.terminal

import java.nio.ByteBuffer
import java.util.Base64
import org.connectbot.sshlib.AuthHandler
import org.connectbot.sshlib.AuthPublicKey
import org.connectbot.sshlib.KeyboardInteractiveCallback
import org.connectbot.sshlib.SshKeys
import org.connectbot.sshlib.SshSigning

/** What a phone signs in to a server with: its own [PhoneKey], or a [GivenKey] the person had before. */
abstract class SshKey {
    internal abstract fun blob(): ByteArray
    internal abstract fun sign(algorithm: String, data: ByteArray): ByteArray

    private fun kind(blob: ByteArray): String = ByteBuffer.wrap(blob).let { bytes -> ByteArray(bytes.int).also(bytes::get).decodeToString() }

    /** The one line a server needs (`authorized_keys`). */
    fun line(name: String): String = blob().let { "${kind(it)} ${Base64.getEncoder().encodeToString(it)} $name" }

    /** Signs in with this key and nothing else: no password is ever asked for or kept. */
    internal val handler = object : AuthHandler {
        override suspend fun onPublicKeysNeeded() = blob().let { blob ->
            val kind = kind(blob)
            // An RSA key signs by a newer rule than its name says; servers refuse the old one.
            (if (kind == "ssh-rsa") listOf("rsa-sha2-512", "rsa-sha2-256") else listOf(kind)).map { AuthPublicKey(it, blob) }
        }
        override suspend fun onSignatureRequest(key: AuthPublicKey, dataToSign: ByteArray) = sign(key.algorithmName, dataToSign)
        override suspend fun onKeyboardInteractivePrompt(name: String, instruction: String, prompts: List<KeyboardInteractiveCallback.Prompt>): List<String>? = null
        override suspend fun onPasswordNeeded(): String? = null
    }
}

/** A private key the person brought along, without a passphrase. */
class GivenKey private constructor(private val text: String, private val blob: ByteArray) : SshKey() {
    override fun blob() = blob
    override fun sign(algorithm: String, data: ByteArray) = SshSigning.sign(algorithm, text, null, data)

    enum class Refused { Unreadable, HasPassphrase }

    companion object {
        /** [onKey] with the key in [text], or [onRefused] with why it can't be used. */
        fun <T> read(text: String, onRefused: (Refused) -> T, onKey: (GivenKey) -> T): T {
            // What a paste loses is the last line break.
            val whole = text.trim() + "\n"
            if ("PRIVATE KEY-----" !in whole) return onRefused(Refused.Unreadable)
            return runCatching { SshSigning.encodePublicKeyBlob(SshKeys.decodePemPrivateKey(whole).public) }.fold(
                onSuccess = { onKey(GivenKey(whole, it)) },
                // The library says it in words only.
                onFailure = { onRefused(if ("passphrase" in it.message.orEmpty()) Refused.HasPassphrase else Refused.Unreadable) },
            )
        }
    }
}
