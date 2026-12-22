package ai.opencode.app

import android.app.ActivityManager
import android.app.Application
import android.app.ApplicationExitInfo
import android.content.Context
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowActivityManager
import java.io.ByteArrayOutputStream

/** The last crash is kept on the phone and shown at the next open, before the app's own code runs (issue #19). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class CrashReportsTests {
    private val context = RuntimeEnvironment.getApplication()
    private val previous = Thread.getDefaultUncaughtExceptionHandler()

    @After fun restoreHandler() = Thread.setDefaultUncaughtExceptionHandler(previous)

    @Test
    fun nothingIsPendingOnAFirstOpen() {
        assertNull(CrashReports.pending(context))
        assertFalse(CrashReports.crashedInStartUp(context))
    }

    @Test
    fun aCrashIsKeptWithItsCauseAndStillReachesAndroid() {
        var reached: Throwable? = null
        Thread.setDefaultUncaughtExceptionHandler { _, error -> reached = error }
        CrashReports.install(context)
        val error = IllegalStateException("outer", IllegalArgumentException("inner"))
        Thread.getDefaultUncaughtExceptionHandler()!!.uncaughtException(Thread.currentThread(), error)

        val report = CrashReports.pending(context)!!
        assertTrue(report, "java.lang.IllegalStateException: outer" in report)
        assertTrue(report, "Caused by: java.lang.IllegalArgumentException: inner" in report)
        assertTrue(report, "(API 35)" in report)
        assertEquals(error, reached)
        assertFalse("a backup would carry the report off the phone", context.filesDir.resolve("crash").exists())
        assertTrue(context.noBackupFilesDir.resolve("crash/last.txt").exists())

        CrashReports.dismiss(context)
        assertNull(CrashReports.pending(context))
    }

    @Test
    fun onlyACrashBeforeStartUpFinishedHoldsStartUpBack() {
        Thread.setDefaultUncaughtExceptionHandler { _, _ -> }
        CrashReports.install(context)
        CrashReports.startUpBegan(context)
        Thread.getDefaultUncaughtExceptionHandler()!!.uncaughtException(Thread.currentThread(), Error("in start-up"))
        assertTrue(CrashReports.crashedInStartUp(context))
        CrashReports.dismiss(context)

        CrashReports.startUpBegan(context)
        CrashReports.startUpFinished(context)
        Thread.getDefaultUncaughtExceptionHandler()!!.uncaughtException(Thread.currentThread(), Error("on a screen"))
        assertFalse(CrashReports.crashedInStartUp(context))
        assertTrue("on a screen" in CrashReports.pending(context)!!)
    }

    @Test
    fun aNativeCrashInStartUpHoldsTheNextStartUpBackUntilItIsSeen() {
        CrashReports.startUpBegan(context)
        exit(ApplicationExitInfo.REASON_CRASH_NATIVE, at = 1_000, trace = tombstone())
        assertTrue(CrashReports.crashedInStartUp(context))
        CrashReports.dismiss(context)
        assertFalse(CrashReports.crashedInStartUp(context))
    }

    @Test
    fun aStartUpAndroidStoppedPartWayDoesNotHoldTheNextOneBack() {
        CrashReports.startUpBegan(context)
        exit(ApplicationExitInfo.REASON_LOW_MEMORY, at = 1_000)
        assertFalse(CrashReports.crashedInStartUp(context))
    }

    @Test
    fun aNativeCrashAndroidRemembersIsReadOnce() {
        exit(ApplicationExitInfo.REASON_CRASH_NATIVE, at = 1_000, trace = tombstone())
        val report = CrashReports.pending(context)!!
        assertTrue(report, "signal 6 (SIGABRT), code -1 (SI_QUEUE)" in report)
        assertTrue(report, "Abort message: glLinkProgram failed" in report)
        assertTrue(report, "Thread: RenderThread" in report)
        assertTrue(report, "#00 pc 000000000001f2a4  /vendor/lib64/egl/libGLES_mali.so (link+52)" in report)
        assertFalse(report, "main" in report.substringAfter("Thread:"))

        CrashReports.dismiss(context)
        assertNull(CrashReports.pending(context))
        exit(ApplicationExitInfo.REASON_CRASH_NATIVE, at = System.currentTimeMillis() + 60_000, trace = null)
        assertTrue("Android kept no stack" in CrashReports.pending(context)!!)
    }

    @Test
    fun aDamagedTraceStillGivesAReport() {
        exit(ApplicationExitInfo.REASON_CRASH_NATIVE, at = 1_000, trace = tombstone().copyOf(40))
        assertTrue("Native crash" in CrashReports.pending(context)!!)
    }

    @Test
    fun ordinaryExitsAndOtherProcessesAreNotCrashes() {
        exit(ApplicationExitInfo.REASON_USER_REQUESTED, at = 1_000)
        exit(ApplicationExitInfo.REASON_LOW_MEMORY, at = 1_001)
        exit(ApplicationExitInfo.REASON_CRASH_NATIVE, at = 1_002, process = "com.google.android.webview:sandboxed_process0")
        assertNull(CrashReports.pending(context))
    }

    @Test
    fun theReportScreenSharesTheTextAndOpensTheApp() {
        val intent = CrashReportActivity.intent(context, "the stack")
        val activity = Robolectric.buildActivity(CrashReportActivity::class.java, intent).setup().get()
        activity.share()
        val chooser = shadowOf(activity).nextStartedActivity
        @Suppress("DEPRECATION")
        val sent = chooser.getParcelableExtra<android.content.Intent>(android.content.Intent.EXTRA_INTENT)!!
        assertEquals("the stack", sent.getStringExtra(android.content.Intent.EXTRA_TEXT))
        activity.openApp()
        assertEquals(MainActivity::class.java.name, shadowOf(activity).nextStartedActivity.component!!.className)
        assertTrue(activity.isFinishing)
    }

    private fun exit(reason: Int, at: Long, trace: ByteArray? = null, process: String = context.packageName) {
        val info = ShadowActivityManager.ApplicationExitInfoBuilder.newBuilder()
            .setReason(reason).setTimestamp(at).setProcessName(process).setDescription("")
            .apply { if (trace != null) setTraceInputStream(trace.inputStream()) }
            .build()
        shadowOf(context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).addApplicationExitInfo(info)
    }

    /** Android's tombstone.proto by hand: crashing thread 7 (RenderThread) beside a healthy main thread. */
    private fun tombstone(): ByteArray = proto {
        varint(5, 6); varint(6, 7)
        message(10) { varint(1, 6); text(2, "SIGABRT"); varint(3, -1L); text(4, "SI_QUEUE") }
        text(14, "glLinkProgram failed")
        message(16) { varint(1, 6); message(2) { varint(1, 6); text(2, "main") } }
        message(16) {
            varint(1, 7)
            message(2) {
                varint(1, 7); text(2, "RenderThread")
                message(4) {
                    varint(1, 0x1f2a4); text(4, "link"); varint(5, 52); text(6, "/vendor/lib64/egl/libGLES_mali.so")
                }
            }
        }
    }

    private class Writer(val out: ByteArrayOutputStream = ByteArrayOutputStream()) {
        fun raw(value: Long) {
            var rest = value
            while (rest and 0x7f.inv() != 0L) { out.write(((rest and 0x7f) or 0x80).toInt()); rest = rest ushr 7 }
            out.write(rest.toInt())
        }
        fun varint(field: Int, value: Long) { raw((field shl 3).toLong()); raw(value) }
        fun bytes(field: Int, value: ByteArray) { raw((field shl 3 or 2).toLong()); raw(value.size.toLong()); out.write(value) }
        fun text(field: Int, value: String) = bytes(field, value.toByteArray())
        fun message(field: Int, body: Writer.() -> Unit) = bytes(field, proto(body))
    }

    private companion object {
        fun proto(body: Writer.() -> Unit): ByteArray = Writer().apply(body).out.toByteArray()
    }
}
