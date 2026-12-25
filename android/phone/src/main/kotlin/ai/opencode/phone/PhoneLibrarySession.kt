package ai.opencode.phone

import java.io.File
import java.io.IOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import kotlin.coroutines.cancellation.CancellationException
import okhttp3.HttpUrl
import okhttp3.Request

/** What one web call returned. Header names are lower case. */
class PhoneHTTPResult(
    val status: Int,
    headers: Map<String, String>,
    val body: ByteArray,
    val url: HttpUrl,
) {
    val headers: Map<String, String> = headers.mapKeys { it.key.lowercase() }

    fun header(name: String): String? = headers[name.lowercase()]
}

/**
 * The app hands in a real session. Tests hand in a fake. No file locks: a sleeping app that holds one in a
 * shared folder is ended.
 */
interface PhoneLibrarySession {
    suspend fun perform(request: Request, writeBodyTo: File?, allowsCellular: Boolean): PhoneHTTPResult

    /** Stops the downloads writing into this folder now. A piece that was not finished is fetched again later. */
    suspend fun cancelDownloads(inFolder: File)

    suspend fun freeBytes(inFolder: File): Long

    suspend fun isOffline(): Boolean

    /** Whether the phone is on a metered network right now. Wi-Fi only means: not metered. */
    suspend fun isCellular(): Boolean
}

/** The sign-in secret stays on huggingface.co. It is never copied onto the file host the website points at. */
object PhoneDownloadGuard {
    fun authorization(url: HttpUrl, secret: String?): String? {
        if (secret.isNullOrEmpty()) return null
        if (!url.host.equals("huggingface.co", ignoreCase = true)) return null
        return if (secret.startsWith("Bearer ")) secret else "Bearer $secret"
    }

    fun strippingSecret(request: Request): Request {
        if (request.url.host.equals("huggingface.co", ignoreCase = true)) return request
        return request.newBuilder().removeHeader("Authorization").build()
    }

    fun request(url: HttpUrl, range: String?, secret: String?): Request {
        val builder = Request.Builder().url(url).get()
        if (range != null) builder.header("Range", range)
        authorization(url, secret)?.let { builder.header("Authorization", it) }
        return strippingSecret(builder.build())
    }
}

internal object PhoneLibraryHTTP {
    fun isRedirect(status: Int): Boolean = status == 301 || status == 302 || status == 303 || status == 307 || status == 308

    fun failure(result: PhoneHTTPResult, repo: String): PhoneModelFailure? {
        if (result.status == 401) {
            if (result.header("x-error-code") == "GatedRepo") return PhoneModelFailure.Gated(repo)
            return PhoneModelFailure.Other("The website refused the download.")
        }
        if (result.status == 404) return PhoneModelFailure.Gone
        if (isRedirect(result.status) || result.status == 200 || result.status == 206) return null
        return PhoneModelFailure.Other("The download stopped (${result.status}).")
    }

    fun mapped(error: Throwable): PhoneModelFailure {
        if (error is PhoneModelFailure) return error
        if (error is CancellationException) return PhoneModelFailure.Other("The download was stopped.")
        val message = error.message.orEmpty()
        if (error is IOException && (message.contains("ENOSPC") || message.contains("No space left", ignoreCase = true))) {
            return PhoneModelFailure.NoSpace(needed = 0, free = 0)
        }
        if (error is UnknownHostException || error is ConnectException || error is SocketTimeoutException ||
            error is NoRouteToHostException || message.contains("Network is unreachable", ignoreCase = true)
        ) {
            return PhoneModelFailure.Offline
        }
        return PhoneModelFailure.Other("The download stopped.")
    }
}
