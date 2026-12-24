// OpenRho origin: new file, iOS `PhoneLock.swift`.
package ai.opencode.core.lock

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlin.coroutines.resume

/** The phone's own lock (fingerprint, face or its code), opened in the moment a choice needs it. */
class PhoneLock(val open: suspend (title: String, sentence: String) -> Answer = { _, _ -> Answer.StayedShut }) {
    enum class Answer {
        Opened, StayedShut,

        /** The phone has no screen lock. */
        NoLock,
    }

    companion object Key : DependencyKey<PhoneLock> {
        override val liveValue = PhoneLock(::openPhoneLock)
        override val testValue = PhoneLock()
    }
}

private suspend fun openPhoneLock(title: String, sentence: String): PhoneLock.Answer {
    val context = dependency(AppContext)
    if (context.getSystemService(KeyguardManager::class.java)?.isDeviceSecure != true) return PhoneLock.Answer.NoLock
    return withContext(Dispatchers.Main) {
        suspendCancellableCoroutine { next ->
            val stop = CancellationSignal()
            next.invokeOnCancellation { stop.cancel() }
            BiometricPrompt.Builder(context)
                .setTitle(title)
                .setDescription(sentence)
                .setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL)
                .build()
                .authenticate(
                    stop,
                    context.mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) {
                            if (next.isActive) next.resume(PhoneLock.Answer.Opened)
                        }

                        override fun onAuthenticationError(code: Int, words: CharSequence?) {
                            if (next.isActive) next.resume(PhoneLock.Answer.StayedShut)
                        }
                    },
                )
        }
    }
}
