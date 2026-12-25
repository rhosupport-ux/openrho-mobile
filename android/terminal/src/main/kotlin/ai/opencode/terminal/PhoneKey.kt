package ai.opencode.terminal

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.PublicKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import org.connectbot.sshlib.AuthHandler
import org.connectbot.sshlib.AuthPublicKey
import org.connectbot.sshlib.KeyboardInteractiveCallback
import org.connectbot.sshlib.SshSigning

/** This phone's own key for servers. The phone's key store makes it and never gives it out, so it can't be copied or backed up. */
class PhoneKey(private val alias: String = "openrho.terminal") {
    private val store = KeyStore.getInstance(STORE).apply { load(null) }

    /** The one line a server needs (`authorized_keys`). */
    fun line(name: String) = "$KIND ${Base64.getEncoder().encodeToString(blob())} $name"

    fun forget() = store.deleteEntry(alias)

    internal fun blob(): ByteArray = SshSigning.encodePublicKeyBlob(public())

    internal fun sign(data: ByteArray): ByteArray {
        val signature = Signature.getInstance("SHA256withECDSA").run {
            initSign(store.getKey(alias, null) as PrivateKey)
            update(data)
            sign()
        }
        return SshSigning.encodeEcdsaSignature(KIND, signature)
    }

    private fun public(): PublicKey {
        if (!store.containsAlias(alias)) {
            KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, STORE).run {
                initialize(
                    KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                        .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                        .setDigests(KeyProperties.DIGEST_SHA256)
                        .build(),
                )
                generateKeyPair()
            }
        }
        return store.getCertificate(alias).publicKey
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val KIND = "ecdsa-sha2-nistp256"
    }

    /** Signs in with this key and nothing else: no password is ever asked for or kept. */
    internal val handler = object : AuthHandler {
        override suspend fun onPublicKeysNeeded() = listOf(AuthPublicKey(KIND, blob()))
        override suspend fun onSignatureRequest(key: AuthPublicKey, dataToSign: ByteArray) = sign(dataToSign)
        override suspend fun onKeyboardInteractivePrompt(name: String, instruction: String, prompts: List<KeyboardInteractiveCallback.Prompt>): List<String>? = null
        override suspend fun onPasswordNeeded(): String? = null
    }
}
