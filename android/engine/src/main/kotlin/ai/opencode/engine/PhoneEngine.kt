package ai.opencode.engine

import android.content.Context
import java.io.Closeable
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.security.SecureRandom
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request

/**
 * Runs a model file on this phone: llama.cpp's own server as a child process of the app (iOS
 * `LoadedPhoneModel`). A model that is too big takes the child down, never the app, and stopping it
 * gives all its memory back at once.
 *
 * It listens on this phone only, and answers only whoever knows the key made for this start: another
 * app on the phone can reach the port, but not use it.
 */
class PhoneEngine(private val programs: File, private val folder: File) {
    constructor(context: Context) : this(File(context.applicationInfo.nativeLibraryDir), context.cacheDir)

    class Failed(message: String) : Exception(message)

    /** The engine is made for 64-bit ARM, which every phone we know has; an emulator on a PC hasn't. */
    val isHere: Boolean get() = File(programs, PROGRAM).isFile

    /** Reads [model] into memory and returns once it can answer. Cancelling takes the child down again. */
    suspend fun start(model: File, window: Int = 8192, threads: Int = threads()): Running = withContext(Dispatchers.IO) {
        val port = ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { it.localPort }
        val key = ByteArray(24).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }
        val log = File(folder, "phone-engine.log")
        val process = ProcessBuilder(command(File(programs, PROGRAM), model, port, window, threads))
            .directory(folder)
            .redirectErrorStream(true)
            .redirectOutput(log)
            .apply {
                environment()["LD_LIBRARY_PATH"] = programs.path
                environment()["LLAMA_API_KEY"] = key
            }
            .start()
        val running = Running(process, "http://127.0.0.1:$port", key)
        try {
            while (!running.isReady()) {
                currentCoroutineContext().ensureActive()
                if (!process.isAlive) throw Failed("The model didn't start (${process.exitValue()}): " + log.tail())
                delay(100)
            }
        } catch (error: Throwable) {
            running.close()
            throw error
        }
        running
    }

    /** One model in memory. [close] frees it. */
    class Running internal constructor(private val process: Process, val url: String, val key: String) : Closeable {
        val isAlive: Boolean get() = process.isAlive

        internal fun isReady(): Boolean = runCatching {
            probe.newCall(Request.Builder().url("$url/health").build()).execute().use { it.isSuccessful }
        }.getOrDefault(false)

        override fun close() {
            process.destroy()
            if (!process.waitFor(2, TimeUnit.SECONDS)) process.destroyForcibly()
        }
    }

    companion object {
        /** The program under the only kind of name Android unpacks. */
        internal const val PROGRAM = "libllama-server.so"

        private val probe = OkHttpClient.Builder().callTimeout(2, TimeUnit.SECONDS).build()

        /** As on the iPhone: two cores stay free for the app. */
        fun threads(cores: Int = Runtime.getRuntime().availableProcessors()): Int = (cores - 2).coerceIn(2, 4)

        internal fun command(program: File, model: File, port: Int, window: Int, threads: Int): List<String> = listOf(
            program.path,
            "--model", model.path,
            "--host", "127.0.0.1", "--port", "$port",
            "--ctx-size", "$window", "--threads", "$threads",
            // One person, one chat. The second copy of old chats it would keep in memory (8 GB allowed) is for servers.
            "--parallel", "1", "--cache-ram", "0",
            // Small models on a phone answer at once, as on the iPhone. A choice for speed, not a cap.
            "--reasoning", "off",
            "--no-ui", "--no-slots", "--offline",
        )

        private fun File.tail(): String = runCatching { readLines().takeLast(6).joinToString(" | ") }.getOrDefault("")
    }
}
