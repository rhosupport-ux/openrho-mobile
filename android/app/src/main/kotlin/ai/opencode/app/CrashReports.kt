package ai.opencode.app

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import java.io.File
import java.time.Instant

/**
 * The last crash, kept on the phone until its owner has seen it. [MainActivity] shows it with
 * [CrashReportActivity] before it touches the app's own code, so an app that crashes at every launch can
 * still say why. Nothing is sent: the owner shares the text.
 *
 * A Kotlin crash is written by [install]'s handler. A native one ends the process before any handler
 * runs, so it is read from Android's exit records at the next open.
 */
object CrashReports {
    private const val START_UP = "start-up"
    private const val MAX_CHARS = 60_000

    /** Out of backup and device transfer: a report leaves this phone only when its person shares it. */
    private fun folder(context: Context) = File(context.noBackupFilesDir, "crash")
    private fun report(context: Context) = File(folder(context), "last.txt")
    private fun startUpMark(context: Context) = File(folder(context), START_UP)
    private fun seen(context: Context) = File(folder(context), "seen")

    /** Keeps an uncaught exception's report, then lets Android end the process as usual. */
    fun install(context: Context) {
        val next = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            runCatching {
                folder(context).mkdirs()
                report(context).writeText(
                    "${header(context, Instant.now())}\nThread: ${thread.name}\n\n${error.stackTraceToString()}".take(MAX_CHARS),
                )
            }
            next?.uncaughtException(thread, error)
        }
    }

    /** Marks start-up as under way before any of it runs: native code that ends the process there runs no handler. */
    fun startUpBegan(context: Context) {
        runCatching {
            folder(context).mkdirs()
            startUpMark(context).createNewFile()
        }
    }

    fun startUpFinished(context: Context) {
        runCatching { startUpMark(context).delete() }
    }

    /**
     * The last start-up never finished and left a crash its owner hasn't seen, so starting again would only repeat
     * it. One Android merely stopped part-way left no crash and holds nothing back.
     */
    fun crashedInStartUp(context: Context): Boolean = startUpMark(context).exists() && pending(context) != null

    /** The crash its owner hasn't seen, or null. */
    fun pending(context: Context): String? = runCatching {
        report(context).takeIf { it.exists() }?.readText() ?: nativeCrash(context)
    }.getOrNull()

    fun dismiss(context: Context) {
        runCatching {
            folder(context).mkdirs()
            seen(context).writeText(System.currentTimeMillis().toString())
            report(context).delete()
            startUpMark(context).delete()
        }
    }

    private fun nativeCrash(context: Context): String? {
        val since = seen(context).takeIf { it.exists() }?.readText()?.toLongOrNull() ?: 0L
        val exit = context.getSystemService(ActivityManager::class.java)
            .getHistoricalProcessExitReasons(context.packageName, 0, 0)
            .filter { it.processName == context.packageName && it.reason == ApplicationExitInfo.REASON_CRASH_NATIVE }
            .maxByOrNull { it.timestamp }
            ?.takeIf { it.timestamp > since } ?: return null
        val trace = runCatching { exit.traceInputStream?.use { it.readBytes() } }.getOrNull()
        val stack = trace?.let { runCatching { Tombstone.describe(it) }.getOrNull() }
            ?: "Android kept no stack it could read. ${exit.description.orEmpty()}"
        return "${header(context, Instant.ofEpochMilli(exit.timestamp))}\nNative crash\n\n$stack".take(MAX_CHARS)
    }

    /** Reads the version from Android itself: the app's own dependencies may not be installed yet. */
    private fun header(context: Context, at: Instant): String {
        val version = runCatching { context.packageManager.getPackageInfo(context.packageName, 0) }.getOrNull()
        return "OpenRho ${version?.versionName} (${version?.longVersionCode})\n${Build.MANUFACTURER} ${Build.MODEL} (${Build.HARDWARE})\n" +
            "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT}), ${Build.SUPPORTED_ABIS.joinToString()}\n$at"
    }
}

/**
 * The few fields of Android's native crash record (`debuggerd/proto/tombstone.proto`) that say what
 * failed: the signal, the abort message and the crashing thread's stack. The rest, which holds memory
 * and log lines, is skipped and never leaves the record.
 */
internal object Tombstone {
    fun describe(bytes: ByteArray): String {
        val fields = fields(bytes)
        val crashed = fields.number(6)
        val lines = ArrayList<String>()
        fields.bytes(10).firstOrNull()?.let(::fields)?.let {
            lines += "signal ${it.number(1)} (${it.text(2)}), code ${it.number(3)?.toInt()} (${it.text(4)})"
        }
        fields.text(14)?.let { lines += "Abort message: $it" }
        fields.bytes(15).forEach { cause -> fields(cause).text(1)?.let { lines += "Cause: $it" } }
        fields.bytes(16).map(::fields).firstOrNull { it.number(1) == crashed }?.bytes(2)?.firstOrNull()?.let(::fields)?.let { thread ->
            lines += "Thread: ${thread.text(2)}"
            thread.bytes(4).map(::fields).forEachIndexed { index, frame ->
                val function = frame.text(4)?.takeIf { it.isNotEmpty() }?.let { " ($it+${frame.number(5) ?: 0})" }.orEmpty()
                val build = frame.text(8)?.takeIf { it.isNotEmpty() }?.let { " (BuildId: $it)" }.orEmpty()
                lines += "#%02d pc %016x  %s%s%s".format(index, frame.number(1) ?: 0L, frame.text(6).orEmpty(), function, build)
            }
        }
        return lines.joinToString("\n")
    }

    private fun List<Pair<Int, Any>>.number(field: Int): Long? = firstNotNullOfOrNull { (id, value) -> (value as? Long)?.takeIf { id == field } }
    private fun List<Pair<Int, Any>>.bytes(field: Int): List<ByteArray> = mapNotNull { (id, value) -> (value as? ByteArray)?.takeIf { id == field } }
    private fun List<Pair<Int, Any>>.text(field: Int): String? = bytes(field).firstOrNull()?.decodeToString()

    /** One protobuf message's fields in order: a number for a varint or fixed field, bytes for the rest. */
    private fun fields(bytes: ByteArray): List<Pair<Int, Any>> {
        val found = ArrayList<Pair<Int, Any>>()
        var at = 0
        fun varint(): Long {
            var value = 0L
            var shift = 0
            while (true) {
                val next = bytes[at++].toInt()
                value = value or ((next and 0x7f).toLong() shl shift)
                if (next and 0x80 == 0) return value
                shift += 7
            }
        }
        fun fixed(size: Int): Long = (0 until size).fold(0L) { value, index -> value or ((bytes[at + index].toLong() and 0xff) shl (8 * index)) }.also { at += size }
        while (at < bytes.size) {
            val key = varint()
            val field = (key ushr 3).toInt()
            found += field to when ((key and 7).toInt()) {
                0 -> varint()
                1 -> fixed(8)
                2 -> varint().toInt().let { size -> bytes.copyOfRange(at, at + size.also { require(it in 0..bytes.size - at) }).also { at += size } }
                5 -> fixed(4)
                else -> error("not a field")
            }
        }
        return found
    }
}
