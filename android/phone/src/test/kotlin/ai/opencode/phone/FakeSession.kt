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
    private val cancelPrefixes = mutableListOf<String>()
    private var holding = false
    private var gate: CompletableDeferred<Unit>? = null
    private val held = AtomicInteger(0)

    /** The whole file. A piece is cut out of it. */
    @Volatile
    var payload: ByteArray = ByteArray(0)

    /** The whole file, by the path in its address. [payload] is used for a path with no entry here. */
    @Volatile
    var payloads: Map<String, ByteArray> = emptyMap()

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

    /** Turns the first byte of the first piece of this file only. */
    @Volatile
    var corruptPath: String? = null

    /** Pieces of these files are held until [releaseAll]. */
    @Volatile
    var holdPaths: Set<String> = emptySet()

    /** What the website's list and file calls answer. */
    @Volatile
    var apiBody: ByteArray? = null

    /** Where the website points for the file itself. Not huggingface.co, so the secret must not go there. */
    @Volatile
    var cdnHost: String = "https://cdn.test"

    /** Pieces whose first byte is at or after this are held until [releaseAll]. Null holds no piece. */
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

    /** Stops the pieces writing into this folder and into every folder below it, as the real downloader does. */
    override suspend fun cancelDownloads(inFolder: File) {
        val path = folderPath(inFolder)
        synchronized(lock) { cancelPrefixes.add(path) }
        releaseAll()
    }

    override suspend fun freeBytes(inFolder: File): Long = free

    override suspend fun isOffline(): Boolean = offline

    override suspend fun isCellular(): Boolean = cellular

    private suspend fun servePiece(url: HttpUrl, request: Request, destination: File?): PhoneHTTPResult {
        val range = parseRange(request.header("Range"))
        val start = range?.first ?: 0
        val name = filePath(url)
        val data = name?.let { payloads[it] } ?: payload
        val folder = destination?.parentFile?.let { folderPath(it) }
        val before = folder?.let { cancelCount(it) } ?: 0
        val heldFrom = holdFromByte?.let { start >= it } ?: false
        val heldFile = name != null && name in holdPaths
        val wait = synchronized(lock) { holding && (heldFrom || heldFile) }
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
        if (folder != null && cancelCount(folder) != before) throw IOException("cancelled")
        if (start >= data.size) return PhoneHTTPResult(416, emptyMap(), ByteArray(0), url)
        val end = minOf(range?.last ?: (data.size - 1), data.size - 1)
        val piece = data.copyOfRange(start, end + 1)
        if ((corruptFirstByte || (corruptPath != null && corruptPath == name)) && start == 0 && piece.isNotEmpty()) {
            piece[0] = (piece[0] + 1).toByte()
        }
        if (destination != null) {
            destination.parentFile?.mkdirs()
            destination.writeBytes(piece)
            return PhoneHTTPResult(206, emptyMap(), ByteArray(0), url)
        }
        return PhoneHTTPResult(206, emptyMap(), piece, url)
    }

    /** How many times this folder or a folder above it was asked to stop. A piece that sees a change is cancelled. */
    private fun cancelCount(path: String): Int = synchronized(lock) {
        cancelPrefixes.count { path == it || path.startsWith(it + File.separator) }
    }

    private fun folderPath(file: File): String = file.absolutePath.trimEnd(File.separatorChar)

    companion object {
        /** The path of the file in the address, after the resolve segment and the commit. */
        fun filePath(url: HttpUrl): String? {
            val parts = url.pathSegments
            val resolve = parts.indexOf("resolve")
            if (resolve < 0 || parts.size <= resolve + 2) return null
            return parts.subList(resolve + 2, parts.size).joinToString("/")
        }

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