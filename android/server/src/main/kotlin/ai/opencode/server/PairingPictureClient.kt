// OpenRho origin: new file. Pairing as LOCKED 13 has it: the same picture in dots on both screens.
package ai.opencode.server

import ai.opencode.core.dependencies.DependencyKey
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** The pictures both screens can draw, in the shared table's order. */
val PAIRING_PICTURES = listOf("windmill", "castle", "frog", "lighthouse")

/**
 * The picture for a computer of the account, where nothing is asked: the same number on every phone and computer,
 * from the two ids both know. It is only what the person looks at, never a proof.
 */
fun accountPicture(machineID: String, deviceID: String): Int {
    val hash = MessageDigest.getInstance("SHA-256").digest("$machineID:$deviceID".toByteArray())
    val first = hash.take(4).fold(0L) { sum, byte -> sum * 256 + (byte.toInt() and 0xFF) }
    return (first % PAIRING_PICTURES.size).toInt()
}

/** Tells the computer what to draw. Nothing here redeems, signs in or changes anything; a failure changes nothing. */
class PairingPictureClient(
    /** A QR code was read (`POST /auth/connect/<code>/seen`): the computer turns into the picture. */
    val seen: suspend (OpenCodePairingLink) -> Unit = {},
    /** The first connection to a computer of the account: which picture this phone draws. */
    val show: suspend (OpenCodeServer, Int) -> Unit = { _, _ -> },
) {
    companion object Key : DependencyKey<PairingPictureClient> {
        override val liveValue: PairingPictureClient by lazy {
            val http = OkHttpClient.Builder().callTimeout(8, TimeUnit.SECONDS).followRedirects(false).build()
            fun send(request: Request) {
                try {
                    http.newCall(request).execute().close()
                } catch (_: java.io.IOException) {
                }
            }
            PairingPictureClient(
                seen = { link ->
                    withContext(Dispatchers.IO) {
                        for (origin in link.redeemOrigins) {
                            val address = "$origin/auth/connect/${link.code}/seen"
                            runCatching { Request.Builder().url(address).post(ByteArray(0).toRequestBody()).build() }.getOrNull()?.let(::send)
                        }
                    }
                },
                show = { server, picture ->
                    withContext(Dispatchers.IO) {
                        runCatching {
                            val request = Request.Builder().url("${server.url.trimEnd('/')}/v1/health?picture=$picture")
                            server.headers.forEach { request.header(it.name, it.value) }
                            request.build()
                        }.getOrNull()?.let(::send)
                    }
                },
            )
        }
        override val testValue = PairingPictureClient()
    }
}
