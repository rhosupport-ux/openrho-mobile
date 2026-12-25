package ai.opencode.devtools.traces

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.ImmediateClock
import ai.opencode.core.dependencies.PasteboardClient
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.dependencies.UuidClient
import ai.opencode.core.diagnostics.DiagnosticsEvent
import ai.opencode.core.diagnostics.DiagnosticsJournal
import ai.opencode.core.diagnostics.DiagnosticsRecorder
import ai.opencode.core.diagnostics.ProblemReportBuilder
import ai.opencode.core.diagnostics.ProblemReportBundle
import ai.opencode.core.diagnostics.ProblemReportContext
import ai.opencode.core.diagnostics.ProblemReportDevice
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.devtools.DevToolsClient
import ai.opencode.devtools.Troubleshooting
import ai.opencode.devtools.traces.TraceUploadsFeature.Action
import ai.opencode.devtools.traces.TraceUploadsFeature.State
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.OpenCodeDelivery
import ai.opencode.server.model.OpenCodeFileReference
import ai.opencode.server.model.OpenCodeUploadEvent
import ai.opencode.server.model.PromptContext
import ai.opencode.core.dependencies.withDependenciesSuspending
import ai.opencode.server.retry.NetworkRetry
import ai.opencode.server.retry.RetryEnvironment
import ai.opencode.server.retry.RetryPolicy
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import java.net.SocketException
import java.util.concurrent.atomic.AtomicInteger
import kotlin.time.Duration
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.time.Instant
import java.util.Base64
import java.util.UUID

private fun event(
    name: String,
    at: Double = 0.0,
    wall: Instant = Instant.ofEpochSecond(1_000),
    kind: DiagnosticsEvent.Kind = DiagnosticsEvent.Kind.Mark,
): DiagnosticsEvent = DiagnosticsEvent(id = UUID.randomUUID(), kind = kind, monotonicSeconds = at, wallDate = wall, name = name)

private class Recorded<T> {
    private val items = mutableListOf<T>()
    val value: List<T> get() = synchronized(this) { items.toList() }
    fun append(item: T) = synchronized(this) { items += item }
}

private class Gate {
    private val channel = Channel<Unit>(Channel.UNLIMITED)
    suspend fun await() {
        channel.receiveCatching()
    }
    fun yield() {
        channel.trySend(Unit)
    }
}

/** JVM tests can't read the app's debuggable flag. */
class TraceUploadsTests {
    @get:Rule val isolation = TestIsolationRule()

    private val context = ProblemReportContext(
        sessionID = "ses_1", serverID = "srv_1",
        screen = "Session", project = "opencode-ios", connection = "Connected",
    )
    private val server = OpenCodeServer(url = "https://box.ts.net:4096", username = "opencode", password = "pw")
    private val id = UUID(0, 0)

    private val haptics = Recorded<String>()

    private fun storeTest(block: suspend CoroutineScope.(Job) -> Unit) = runBlocking {
        val job = Job()
        try {
            block(job)
        } finally {
            job.cancel()
        }
    }

    private fun CoroutineScope.store(
        job: Job,
        state: State = State(),
        dependencies: ai.opencode.core.dependencies.DependencyValues.Builder.() -> Unit,
    ): TestStore<State, Action> = TestStore(state, TraceUploadsFeature(), CoroutineScope(coroutineContext + job)) {
        this[SharedStore] = SharedStore.inMemory()
        this[UuidClient] = UuidClient.incrementing()
        this[HapticsClient] = HapticsClient(play = { haptics.append(it.name) })
        dependencies()
    }

    private fun report(id: UUID = this.id, destination: ProblemReportDestination? = null) =
        State.Report(id = id, context = context, destination = destination)

    @Test
    fun nothingOpensWithDeveloperModeOff() = storeTest { job ->
        val store = store(job) { this[ProblemReporting] = ProblemReporting(isEnabled = { false }) }
        store.send(Action.Task)
        store.send(Action.ReportProblemTapped(context, null))
        store.finish()
    }

    @Test
    fun withNoSessionTheReportIsSharedFromThisPhoneWithThePreviousRun() = storeTest { job ->
        val bundles = Recorded<ProblemReportBundle>()
        val types = Recorded<String>()
        val screenshotCalls = Recorded<Unit>()
        val directory = Files.createTempDirectory("reports-test-").toFile()
        try {
            // The run before: one event, long ago.
            val earlier = DiagnosticsJournal(directory = directory, build = "1 (1)")
            earlier.open(recording = true)
            earlier.append(event("previous_run_step", wall = Instant.ofEpochSecond(0)))
            earlier.flush()
            val recorder = DiagnosticsRecorder(enabled = true, journal = DiagnosticsJournal(directory = directory, build = "1 (1)"))
            recorder.recordMark("app_launch", sessionID = null)

            val store = store(job, State(crashedLastRun = true)) {
                this[DateClient] = DateClient.constant(Instant.ofEpochSecond(10_000))
                this[ProblemReportCapture] = ProblemReportCapture {
                    screenshotCalls.append(Unit)
                    byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte())
                }
                this[DiagnosticsRecorder] = recorder
                this[DevToolsClient] = DevToolsClient(
                    appLog = { listOf("2026-10-18T12:00:00Z info app: Launch") },
                    writeBundle = { bundle -> bundles.append(bundle); File("report.zip") },
                    shareFile = { _, type -> types.append(type) },
                )
                this[ProblemReporting] = ProblemReporting(isEnabled = { true })
            }

            // Launching shares nothing by itself, even with a crash noted.
            store.send(Action.Task)
            assertTrue(bundles.value.isEmpty())

            store.send(Action.ReportProblemTapped(context, null)) { it.copy(report = report()) }
            store.send(Action.NoteChanged("Stream hung on resume")) { it.copy(report = it.report?.copy(note = "Stream hung on resume")) }
            store.send(Action.SendTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
            // The share sheet opens and the report stays, note and all, until the person closes it.
            store.receive(Action.Shared(id, true), timeout = kotlin.time.Duration.parse("5s")) {
                it.copy(crashedLastRun = false, report = it.report?.copy(phase = State.Report.Phase.Composing))
            }
            assertEquals(listOf("confirm"), haptics.value)
            assertEquals("Screenshot is off by default", 0, screenshotCalls.value.size)
            assertEquals(listOf("application/zip"), types.value)

            val bundle = bundles.value.first()
            assertTrue(bundle.report.crashedLastRun)
            assertEquals("Stream hung on resume", bundle.report.note)
            assertEquals("ses_1", bundle.report.context.sessionID)
            assertEquals("srv_1", bundle.report.context.serverID)
            assertNotNull(bundle.files[ProblemReportBundle.File.PREVIOUS_RUN])
            assertNotNull(bundle.files[ProblemReportBundle.File.APP_LOG])
            assertNull(bundle.files[ProblemReportBundle.File.SCREENSHOT])

            store.send(Action.CancelTapped) { it.copy(report = null) }
            store.finish()
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun aShareSheetThatCantOpenSaysSoAndTriesAgain() = storeTest { job ->
        val bundles = Recorded<ProblemReportBundle>()
        var attempt = 0
        val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte())
        val store = store(job) {
            this[DateClient] = DateClient.constant(Instant.ofEpochSecond(1_000))
            this[ProblemReportCapture] = ProblemReportCapture { jpeg }
            this[ProblemReporting] = ProblemReporting(isEnabled = { true })
            this[DevToolsClient] = DevToolsClient(
                writeBundle = { bundle -> bundles.append(bundle); File("report.zip") },
                shareFile = { _, _ -> synchronized(this@TraceUploadsTests) { attempt += 1; check(attempt > 1) } },
            )
        }

        store.send(Action.ReportProblemTapped(context, null)) { it.copy(report = report()) }
        store.send(Action.IncludeScreenshotChanged(true)) { it.copy(report = it.report?.copy(includesScreenshot = true)) }
        store.send(Action.SendTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        store.receive(Action.Shared(id, false)) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Failed)) }
        store.send(Action.TryAgainTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        store.receive(Action.Shared(id, true)) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Composing)) }
        assertEquals(listOf("confirm", "confirm"), haptics.value)
        assertEquals(2, bundles.value.size)
        assertArrayEquals(jpeg, bundles.value.last().files[ProblemReportBundle.File.SCREENSHOT])
    }

    private data class Prompt(val sessionID: String, val text: String, val files: List<OpenCodeFileReference>, val messageID: String, val delivery: OpenCodeDelivery)

    @Test
    fun aSentReportReachesItsSessionWithTheReportAttached() = storeTest { job ->
        val prompts = Recorded<Prompt>()
        val uploads = Recorded<Triple<String?, String, String>>()
        val copied = Recorded<String>()
        val clock = TestClock()
        val gate = Gate()
        val destination = ProblemReportDestination(server = server, sessionID = "ses_1", directory = "/work/app")
        val recorder = DiagnosticsRecorder(enabled = true).apply { recordMark("app_launch", sessionID = null) }
        val store = store(job) {
            this[DateClient] = DateClient.constant(Instant.ofEpochSecond(10_000))
            this[Clock] = clock
            this[DiagnosticsRecorder] = recorder
            this[ProblemReporting] = ProblemReporting(isEnabled = { true })
            this[PasteboardClient] = PasteboardClient(setURL = {}, setString = { copied.append(it) })
            // The composer's upload, then a prompt that carries the file.
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                uploadFile = { _, directory, file, name ->
                    uploads.append(Triple(directory, name, runCatching { file.readText() }.getOrDefault("")))
                    flowOf(OpenCodeUploadEvent.Finished("/tmp/opencode/uploads/1/$name"))
                },
                sendPrompt = { _, sessionID, text, _, files, messageID, delivery ->
                    prompts.append(Prompt(sessionID, text, files, messageID, delivery))
                    gate.await()
                },
            )
        }

        store.send(Action.ReportProblemTapped(context, destination)) { it.copy(report = report(destination = destination)) }
        store.send(Action.NoteChanged("Composer jumped")) { it.copy(report = it.report?.copy(note = "Composer jumped")) }
        store.send(Action.SendTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        gate.yield()
        store.receive(Action.SentToSession(id, true), timeout = kotlin.time.Duration.parse("5s")) {
            it.copy(report = it.report?.copy(phase = State.Report.Phase.Sent), toast = State.Toast.SentToSession)
        }
        assertEquals(listOf("confirm", "success"), haptics.value)
        store.send(Action.CopyReportIDTapped) { it.copy(report = it.report?.copy(copiedReportID = true)) }
        store.send(Action.Dismissed) { it.copy(report = null) }
        assertEquals(listOf("00000000"), copied.value)

        assertEquals(1, prompts.value.size)
        val (sessionID, text, files, messageID, delivery) = prompts.value.first()
        assertEquals("ses_1", sessionID)
        assertEquals(OpenCodeDelivery.Queue, delivery)
        assertEquals(ProblemReportBuilder.sessionMessageID(id), messageID)
        // The message stays short; the full report rides as a file the agent reads with its tools.
        assertEquals(listOf(OpenCodeFileReference(name = "report-00000000.md", mime = "text/markdown", path = "/tmp/opencode/uploads/1/report-00000000.md")), files)
        val lines = text.split("\n")
        assertTrue(lines[0], lines[0].startsWith("[problem report 00000000 · "))
        assertEquals(
            listOf(
                "Sent from Report a Problem in the OpenRho Android app (Developer Mode). Report ID: 00000000-0000-0000-0000-000000000000",
                "",
                "> Composer jumped",
                "",
                "The full report (device, build, screen, timeline and app log) is attached as report-00000000.md; read it with your file tools.",
            ),
            lines.drop(1),
        )
        assertFalse(text.contains("Recent timeline:"))
        assertEquals(1, uploads.value.size)
        val (directory, name, attachment) = uploads.value.first()
        assertEquals("/work/app", directory)
        assertEquals("report-00000000.md", name)
        assertTrue(attachment, attachment.startsWith("## OpenRho Android: Problem report"))
        assertTrue(attachment.contains("> Composer jumped"))
        assertTrue(attachment.contains("- Screen: Session `ses_1` in opencode-ios"))
        assertTrue(attachment.contains("Recent timeline:"))
        assertTrue(attachment.contains("## Timeline"))
        assertTrue(attachment.contains("app_launch"))
        assertFalse(attachment.contains("://"))
        assertFalse(attachment.contains("box.ts.net"))

        clock.advance(TraceUploadsFeature.TOAST_DURATION)
        store.receive(Action.ToastExpired) { it.copy(toast = null) }
    }

    @Test
    fun whereFilesArentSupportedTheReportGoesInlineAndTryAgainIsAdmittedOnce() = storeTest { job ->
        val prompts = Recorded<String>()
        val attachmentUploads = Recorded<Unit>()
        val messageIDs = Recorded<String?>()
        var attempt = 0
        val destination = ProblemReportDestination(server = server, sessionID = "ses_recent")
        val store = store(job) {
            this[DateClient] = DateClient.constant(Instant.ofEpochSecond(10_000))
            this[Clock] = ImmediateClock()
            this[ProblemReporting] = ProblemReporting(isEnabled = { true })
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                uploadFile = { _, _, _, _ ->
                    attachmentUploads.append(Unit)
                    flow { throw OpenCodeClientError.uploadsUnsupported }
                },
                sendDeliveredPrompt = { _, _, text, _ ->
                    prompts.append(text)
                    val current = PromptContext.messageID.current()
                    messageIDs.append(current)
                    val first = synchronized(this@TraceUploadsTests) { attempt += 1; attempt == 1 }
                    if (first) throw OpenCodeClientError("Session not found.", statusCode = 404)
                    current ?: "msg_1"
                },
            )
        }

        store.send(Action.ReportProblemTapped(context, destination)) { it.copy(report = report(destination = destination)) }
        store.send(Action.SendTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        // No file support: remembered, and the whole summary goes inline.
        store.receive(Action.UploadsUnsupported(server.persistenceID))
        store.receive(Action.SentToSession(id, false)) {
            it.copy(report = it.report?.copy(phase = State.Report.Phase.Failed), toast = State.Toast.SessionFailed)
        }
        store.receive(Action.ToastExpired) { it.copy(toast = null) }
        assertTrue(prompts.value[0].contains("## OpenRho Android: Problem report"))

        store.send(Action.TryAgainTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        store.receive(Action.SentToSession(id, true)) {
            it.copy(report = it.report?.copy(phase = State.Report.Phase.Sent), toast = State.Toast.SentToSession)
        }
        store.receive(Action.ToastExpired) { it.copy(toast = null) }
        assertEquals(prompts.value[0], prompts.value[1])
        assertEquals(listOf("confirm", "error", "confirm", "success"), haptics.value)
        // Stable per report, so the server admits it once however often it's sent.
        assertEquals(listOf(ProblemReportBuilder.sessionMessageID(id), ProblemReportBuilder.sessionMessageID(id)), messageIDs.value)
        assertTrue(messageIDs.value[0]?.startsWith("msg_") == true)

        // The next report to this server doesn't try to attach.
        val second = UUID(0, 1)
        store.send(Action.Dismissed) { it.copy(report = null) }
        store.send(Action.ReportProblemTapped(context, destination)) { it.copy(report = report(id = second, destination = destination)) }
        store.send(Action.SendTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        store.receive(Action.SentToSession(second, true)) {
            it.copy(report = it.report?.copy(phase = State.Report.Phase.Sent), toast = State.Toast.SentToSession)
        }
        store.receive(Action.ToastExpired) { it.copy(toast = null) }
        assertEquals(1, attachmentUploads.value.size)
        assertEquals(3, prompts.value.size)
        assertTrue(prompts.value[2].contains("## OpenRho Android: Problem report"))
    }

    @Test
    fun aFailedAttachmentUploadSendsTheReportInline() = storeTest { job ->
        val prompts = Recorded<String>()
        val destination = ProblemReportDestination(server = server, sessionID = "ses_1", directory = "/work/app")
        val store = store(job) {
            this[DateClient] = DateClient.constant(Instant.ofEpochSecond(10_000))
            this[Clock] = ImmediateClock()
            this[ProblemReporting] = ProblemReporting(isEnabled = { true })
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                uploadFile = { _, _, _, _ -> flow { throw OpenCodeClientError("The server returned HTTP 500.", statusCode = 500) } },
                sendDeliveredPrompt = { _, _, text, _ ->
                    prompts.append(text)
                    "msg_1"
                },
            )
        }

        store.send(Action.ReportProblemTapped(context, destination)) { it.copy(report = report(destination = destination)) }
        store.send(Action.SendTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        // A one-off failure isn't remembered as unsupported.
        store.receive(Action.SentToSession(id, true)) {
            it.copy(report = it.report?.copy(phase = State.Report.Phase.Sent), toast = State.Toast.SentToSession)
        }
        store.receive(Action.ToastExpired) { it.copy(toast = null) }
        assertEquals(1, prompts.value.size)
        assertFalse(prompts.value[0].contains("Trace ("))
        assertTrue(prompts.value[0].contains("## OpenRho Android: Problem report"))
    }

    @Test
    fun closingWhileTheSummaryIsStillSendingCancelsItAndTryAgainWaits() = storeTest { job ->
        val started = CompletableDeferred<Unit>()
        var starts = 0
        val destination = ProblemReportDestination(server = server, sessionID = "ses_1")
        val store = store(job) {
            this[DateClient] = DateClient.constant(Instant.ofEpochSecond(10_000))
            this[Clock] = ImmediateClock()
            this[ProblemReporting] = ProblemReporting(isEnabled = { true })
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                uploadFile = { _, _, _, name -> flowOf(OpenCodeUploadEvent.Finished("/tmp/$name")) },
                sendPrompt = { _, _, _, _, _, _, _ ->
                    synchronized(this@TraceUploadsTests) { starts += 1 }
                    started.complete(Unit)
                    awaitCancellation()
                },
            )
        }

        store.send(Action.ReportProblemTapped(context, destination)) { it.copy(report = report(destination = destination)) }
        store.send(Action.SendTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        started.await()
        // Still sending to the session: Try Again does nothing.
        store.send(Action.TryAgainTapped)
        store.send(Action.Dismissed) { it.copy(report = null) }
        store.finish()
        assertEquals(1, starts)
    }

    @Test
    fun aSessionThatCantBeReachedSaysSo() = storeTest { job ->
        val destination = ProblemReportDestination(server = server, sessionID = "ses_1")
        val store = store(job) {
            this[DateClient] = DateClient.constant(Instant.ofEpochSecond(10_000))
            this[Clock] = ImmediateClock()
            this[ProblemReporting] = ProblemReporting(isEnabled = { true })
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                uploadFile = { _, _, _, name -> flowOf(OpenCodeUploadEvent.Finished("/tmp/$name")) },
                sendPrompt = { _, _, _, _, _, _, _ -> throw OpenCodeClientError("Session not found.", statusCode = 404) },
            )
        }

        store.send(Action.ReportProblemTapped(context, destination)) { it.copy(report = report(destination = destination)) }
        store.send(Action.SendTapped) { it.copy(report = it.report?.copy(phase = State.Report.Phase.Sending)) }
        store.receive(Action.SentToSession(id, false)) {
            it.copy(report = it.report?.copy(phase = State.Report.Phase.Failed), toast = State.Toast.SessionFailed)
        }
        store.receive(Action.ToastExpired) { it.copy(toast = null) }
        assertEquals(listOf("confirm", "error"), haptics.value)
    }

    @Test
    fun noReportOutputCarriesTheServerAddressOrUsername() {
        val secret = OpenCodeServer(url = "https://secret-box.ts.net:4096", username = "kituser", password = "pw")
        val device = ProblemReportDevice(appVersion = "0.1.0", build = "37", distribution = "TestFlight", system = "iOS 26.0", model = "iPhone18,2")
        // An older caller's raw persistence ID is hashed too.
        for (serverID in listOf(ProblemReportBuilder.serverKey(secret.persistenceID), secret.persistenceID)) {
            val bundle = ProblemReportBuilder.make(
                id = id, note = "note", context = context.copy(serverID = serverID), device = device, now = Instant.ofEpochSecond(1_000),
                events = listOf(event("app_launch", kind = DiagnosticsEvent.Kind.Lifecycle)), screenshot = null,
            )
            val raw = bundle.copy(report = bundle.report.copy(context = bundle.report.context.copy(serverID = secret.persistenceID)))
            val outputs = listOf(
                ProblemReportBuilder.summary(bundle.report, hasScreenshot = false),
                ProblemReportBuilder.summary(raw.report, hasScreenshot = false),
                ProblemReportBuilder.sessionMessage(bundle),
                ProblemReportBuilder.sessionMessage(raw),
                ProblemReportBuilder.sessionMessageWithAttachment(bundle),
                ProblemReportBuilder.attachment(bundle),
            )
            for (output in outputs) {
                assertFalse(output, output.contains("://"))
                assertFalse(output, output.contains(":\\/\\/"))
                assertFalse(output.contains("kituser"))
                assertFalse(output.contains("secret-box"))
            }
        }
    }

}

class DiagnosticsPrivacyTests {
    @get:Rule val isolation = TestIsolationRule()

    /**
     * Application state is whether an activity is resumed; a secure first responder is a
     * `FLAG_SECURE` window.
     */
    @Test
    fun screenshotsOnlyInTheForegroundAndAwayFromCredentials() {
        assertTrue(WindowSnapshot.isAllowed(isActive = true, credentialSurfaces = 0, isSecureWindow = false))
        assertFalse(WindowSnapshot.isAllowed(isActive = false, credentialSurfaces = 0, isSecureWindow = false))
        assertFalse(WindowSnapshot.isAllowed(isActive = true, credentialSurfaces = 1, isSecureWindow = false))
        assertFalse(WindowSnapshot.isAllowed(isActive = true, credentialSurfaces = 0, isSecureWindow = true))
    }

    @Test
    fun diagnosticsIndexesMetricsByRequest() {
        val metrics = event("network_metrics", kind = DiagnosticsEvent.Kind.NetworkMetrics).copy(requestID = "r1")
        val end = event("request_end", kind = DiagnosticsEvent.Kind.RequestEnd).copy(requestID = "r1")
        assertEquals("network_metrics", Troubleshooting.metricsByRequest(listOf(end, metrics))["r1"]?.name)
    }
}
