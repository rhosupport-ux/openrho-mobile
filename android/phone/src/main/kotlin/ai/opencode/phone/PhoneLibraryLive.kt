package ai.opencode.phone

import android.app.ActivityManager
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.storage.StorageManager
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.job
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

/** The one models folder. Private to the app, so nothing else reads or writes it. */
object PhoneLibraryFiles {
    fun folder(context: Context): File = File(context.filesDir, "models")
}

/** The phone's own facts: free room, memory and the network. A fake in tests. */
interface PhoneDevice {
    fun freeBytes(folder: File): Long
    fun isOffline(): Boolean
    fun isMetered(): Boolean
    fun totalMemoryBytes(): Long
}

class AndroidPhoneDevice(private val context: Context) : PhoneDevice {
    override fun freeBytes(folder: File): Long {
        val storage = context.getSystemService(StorageManager::class.java)
        if (storage != null) {
            try {
                return storage.getAllocatableBytes(StorageManager.UUID_DEFAULT)
            } catch (_: IOException) {
                // The plain free space below still answers.
            } catch (_: SecurityException) {
            }
        }
        var probe = folder
        while (!probe.exists() && probe.parentFile != null) {
            probe = probe.parentFile!!
        }
        return probe.usableSpace
    }

    override fun isOffline(): Boolean {
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return true
        val network = manager.activeNetwork ?: return true
        val capabilities = manager.getNetworkCapabilities(network) ?: return true
        return !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    override fun isMetered(): Boolean {
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return true
        val network = manager.activeNetwork ?: return true
        val capabilities = manager.getNetworkCapabilities(network) ?: return true
        return !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    override fun totalMemoryBytes(): Long {
        val manager = context.getSystemService(ActivityManager::class.java) ?: return 0
        val info = ActivityManager.MemoryInfo()
        manager.getMemoryInfo(info)
        return info.totalMem
    }
}

/**
 * The real downloader: OkHttp, one call per piece, the body written straight to the piece's file.
 *
 * Redirects are followed by hand so the sign-in secret only ever goes to huggingface.co. A resumed answer
 * that is not 206, or that has another length, is refused before a byte is written.
 */
class PhoneLibraryLiveSession(
    private val folder: File,
    private val client: OkHttpClient,
    private val device: PhoneDevice,
) : PhoneLibrarySession, AutoCloseable {
    constructor(context: Context, folder: File) : this(folder, defaultClient(), AndroidPhoneDevice(context))

    constructor(context: Context, folder: File, client: OkHttpClient) : this(folder, client, AndroidPhoneDevice(context))

    companion object {
        private const val maxRedirects = 5

        private val sharedClient: OkHttpClient by lazy {
            OkHttpClient.Builder()
                .followRedirects(false)
                .followSslRedirects(false)
                .build()
        }

        /** One client for the app: its connection pool and threads are shared by every download. */
        fun defaultClient(): OkHttpClient = sharedClient
    }

    private val active = ConcurrentHashMap<String, MutableSet<Call>>()

    private fun folderKey(folder: File): String = folder.absolutePath.trimEnd(File.separatorChar)

    private fun callsIn(folder: File): MutableSet<Call> =
        active.computeIfAbsent(folderKey(folder)) { ConcurrentHashMap.newKeySet() }

    override suspend fun perform(request: Request, writeBodyTo: File?, allowsCellular: Boolean): PhoneHTTPResult {
        if (!allowsCellular && device.isMetered()) throw PhoneModelFailure.NeedsWiFi
        val job = currentCoroutineContext().job
        return withContext(Dispatchers.IO) { execute(request, writeBodyTo, job) }
    }

    /**
     * Stops the downloads writing into this folder now, and into every folder below it. A piece that was not
     * finished is fetched again later.
     */
    override suspend fun cancelDownloads(inFolder: File) {
        val prefix = folderKey(inFolder)
        for ((path, calls) in active) {
            if (path == prefix || path.startsWith(prefix + File.separator)) {
                calls.toList().forEach { it.cancel() }
            }
        }
    }

    override suspend fun freeBytes(inFolder: File): Long = device.freeBytes(inFolder)

    override suspend fun isOffline(): Boolean = device.isOffline()

    override suspend fun isCellular(): Boolean = device.isMetered()

    /** The phone's whole memory, for [PhoneModelFit.verdict]. */
    fun totalMemoryBytes(): Long = device.totalMemoryBytes()

    override fun close() {
        for (calls in active.values) calls.toList().forEach { it.cancel() }
        active.clear()
    }

    private fun execute(original: Request, writeBodyTo: File?, job: Job): PhoneHTTPResult {
        var request = PhoneDownloadGuard.strippingSecret(original)
        var hops = 0
        while (true) {
            val call = client.newCall(request)
            job.invokeOnCompletion { call.cancel() }
            track(writeBodyTo, call)
            val response = try {
                call.execute()
            } catch (error: IOException) {
                untrack(writeBodyTo, call)
                throw error
            }
            try {
                val location = response.header("Location")
                if (PhoneLibraryHTTP.isRedirect(response.code) && hops < maxRedirects && location != null) {
                    val next = request.url.resolve(location)
                    if (next != null) {
                        // The secret is kept for huggingface.co and dropped for every other host.
                        request = PhoneDownloadGuard.strippingSecret(request.newBuilder().url(next).build())
                        hops += 1
                        continue
                    }
                }
                return readResponse(request, response, writeBodyTo)
            } finally {
                response.close()
                untrack(writeBodyTo, call)
            }
        }
    }

    private fun readResponse(request: Request, response: Response, writeBodyTo: File?): PhoneHTTPResult {
        val headers = response.headers.toMultimap().mapValues { it.value.joinToString(", ") }
        val range = parseRange(request.header("Range"))
        if (range != null && response.code != 206) {
            throw PhoneModelFailure.Other("The download did not resume.")
        }
        if (writeBodyTo == null) {
            val length = response.body.contentLength()
            if (range != null && length >= 0 && length != range.length) {
                throw PhoneModelFailure.Other("The download did not resume.")
            }
            // A range ask is a question about where the file is, not a wish to read it.
            val body = if (range != null) ByteArray(0) else response.body.bytes()
            return PhoneHTTPResult(response.code, headers, body, response.request.url)
        }
        val length = response.body.contentLength()
        if (range != null && length >= 0 && length != range.length) {
            throw PhoneModelFailure.Other("A piece of the file came back the wrong size.")
        }
        writeBodyTo.parentFile?.mkdirs()
        var written = 0L
        response.body.byteStream().use { input ->
            writeBodyTo.outputStream().use { output ->
                val buffer = ByteArray(1 shl 20)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    output.write(buffer, 0, read)
                    written += read
                }
            }
        }
        if (range != null && written != range.length) {
            writeBodyTo.delete()
            throw PhoneModelFailure.Other("A piece of the file came back the wrong size.")
        }
        return PhoneHTTPResult(response.code, headers, ByteArray(0), response.request.url)
    }

    private fun track(writeBodyTo: File?, call: Call) {
        val part = writeBodyTo?.parentFile ?: return
        callsIn(part).add(call)
    }

    private fun untrack(writeBodyTo: File?, call: Call) {
        val part = writeBodyTo?.parentFile ?: return
        active[folderKey(part)]?.remove(call)
    }

    private data class ByteRange(val start: Long, val end: Long) {
        val length: Long get() = end - start + 1
    }

    private fun parseRange(text: String?): ByteRange? {
        if (text == null || !text.startsWith("bytes=")) return null
        val parts = text.removePrefix("bytes=").split("-", limit = 2)
        if (parts.size != 2) return null
        val start = parts[0].toLongOrNull() ?: return null
        val end = parts[1].toLongOrNull() ?: return null
        if (end < start) return null
        return ByteRange(start, end)
    }
}
