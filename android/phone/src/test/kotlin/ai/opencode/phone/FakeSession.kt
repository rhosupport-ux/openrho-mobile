package ai.opencode.phone

import java.io.File
import java.io.IOException
import java.net.UnknownHostException
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import okhttp3.HttpUrl
import okhttp3.Request

/** A session for tests: answers like the website and its file host, and remembers every call. */
class FakeSession : PhoneLibrarySession {
    data class Call(
        val url: HttpUrl,
        val authorization: String?,
        val range: String?,
        val destination: String?,
    )

    private val lock = Any()
    private val storedCalls = mutableListOf<Call>()
    private val generations = mutableMapOf<String, Int>()
    private var holding = false
    private var gate: CompletableDeferred<Unit>? = null
    private val held = AtomicInteger(0)

    /** The whole file. A piece is cut out of it. */
    @Volatile
    var payload: ByteArray = ByteArray(0)

    /** Free space the folder reports. */
    @Volatile
    var free: Long = 100L * 1024 * 1024 * 1024

    @Volatile
    var offline: Boolean = false

    @Volatile
    var cellular: Boolean = false

    @Volatile
    var gated: Boolean = false

    /** Turns the first byte of the first piece, so the check value does not match. */
    @Volatile
    var corruptFirstByte: Boolean = false

    /** What the website's list and file calls answer. */
    @Volatile
    var apiBody: ByteArray? = null

    /** Where the website points for the file itself. Not huggingface.co, so the secret must not go there. */
    @Volatile
    var cdnHost: String = "https://cdn.test"

    /** Pieces whose first byte is at or after this are held until [releaseAll]. Null holds every piece. */
    @Volatile
    var holdFromByte: Int? = null

    val calls: List<Call> get() = synchronized(lock) { storedCalls.toList() }

    val heldCount: Int get() = held.get()

    fun startHolding() {
        synchronized(lock) {
            holding = true
            gate = CompletableDeferred()
        }
    }

    fun releaseAll() {
        val waiting = synchronized(lock) {
            holding = false
            gate.also { gate = null }
        }
        waiting?.complete(Unit)
    }

    override suspend fun perform(request: Request, writeBodyTo: File?, allowsCellular: Boolean): PhoneHTTPResult {
        val url = request.url
        synchronized(lock) {
            storedCalls.add(
                Call(
                    url = url,
                    authorization = request.header("Authorization"),
                    range = request.header("Range"),
                    destination = writeBodyTo?.path,
                ),
            )
        }
        if (offline) throw UnknownHostException("offline")
        if (cellular && !allowsCellular) throw PhoneModelFailure.NeedsWiFi
        if (url.host == "huggingface.co") {
            if (url.encodedPath.startsWith("/api/models")) {
                val body = apiBody ?: throw IOException("no list")
                return PhoneHTTPResult(200, emptyMap(), body, url)
            }
            if (gated) return PhoneHTTPResult(401, mapOf("x-error-code" to "GatedRepo"), ByteArray(0), url)
            if (!url.encodedPath.contains("/resolve/")) return PhoneHTTPResult(404, emptyMap(), ByteArray(0), url)
            if (writeBodyTo != null) {
                // The app follows the redirect of a download itself.
                return servePiece(url, request, writeBodyTo)
            }
            return PhoneHTTPResult(
                status = 302,
                headers = mapOf("location" to cdnHost + url.encodedPath + "?signed=1"),
                body = ByteArray(0),
                url = url,
            )
        }
        return servePiece(url, request, writeBodyTo)
    }

    override suspend fun cancelDownloads(inFolder: File) {
        synchronized(lock) { generations[folderPath(inFolder)] = (generations[folderPath(inFolder)] ?: 0) + 1 }
        releaseAll()
    }

    override suspend fun freeBytes(inFolder: File): Long = free

    override suspend fun isOffline(): Boolean = offline

    override suspend fun isCellular(): Boolean = cellular

    private suspend fun servePiece(url: HttpUrl, request: Request, destination: File?): PhoneHTTPResult {
        val range = parseRange(request.header("Range"))
        val start = range?.first ?: 0
        val folder = destination?.parentFile?.let { folderPath(it) }
        val before = folder?.let { generation(it) } ?: 0
        val wait = synchronized(lock) {
            val from = holdFromByte
            holding && (from == null || start >= from)
        }
        if (wait) {
            val waiting = synchronized(lock) { gate }
            if (waiting != null) {
                held.incrementAndGet()
                try {
                    waiting.await()
                } finally {
                    held.decrementAndGet()
                }
            }
        }
        if (folder != null && generation(folder) != before) throw IOException("cancelled")
        if (start >= payload.size) return PhoneHTTPResult(416, emptyMap(), ByteArray(0), url)
        val end = minOf(range?.last ?: (payload.size - 1), payload.size - 1)
        val piece = payload.copyOfRange(start, end + 1)
        if (corruptFirstByte && start == 0 && piece.isNotEmpty()) piece[0] = (piece[0] + 1).toByte()
        if (destination != null) {
            destination.parentFile?.mkdirs()
            destination.writeBytes(piece)
            return PhoneHTTPResult(206, emptyMap(), ByteArray(0), url)
        }
        return PhoneHTTPResult(206, emptyMap(), piece, url)
    }

    private fun generation(path: String): Int = synchronized(lock) { generations[path] ?: 0 }

    private fun folderPath(url: File): String = url.absolutePath.trimEnd('/')

    companion object {
        fun parseRange(text: String?): IntRange? {
            if (text == null || !text.startsWith("bytes=")) return null
            val parts = text.removePrefix("bytes=").split("-", limit = 2)
            if (parts.size != 2) return null
            val start = parts[0].toIntOrNull() ?: return null
            val end = parts[1].toIntOrNull() ?: return null
            if (end < start) return null
            return start..end
        }
    }
}
