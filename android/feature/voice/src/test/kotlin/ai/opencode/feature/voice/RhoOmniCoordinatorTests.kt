// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.DependencyValues
import ai.opencode.server.OpenCodeServer
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.time.Instant

/** A fake omni socket: the test drives server events, and records the app's commands. */
class FakeOmniSocket(val target: RhoOmniTarget, val config: RhoOmniSessionConfig, val id: Int) {
    private val serverEvents = Channel<RhoOmniServerEvent>(Channel.UNLIMITED)
    val events: Flow<RhoOmniServerEvent> = serverEvents.consumeAsFlow()
    private val lock = Any()
    private val sent = mutableListOf<RhoOmniCommand>()
    val commands: List<RhoOmniCommand> get() = synchronized(lock) { sent.toList() }
    @Volatile var closed = false

    fun yieldEvent(event: RhoOmniServerEvent) {
        serverEvents.trySend(event)
    }

    fun finish(error: Throwable?) {
        serverEvents.close(error)
    }

    suspend fun send(command: RhoOmniCommand) {
        synchronized(lock) { sent += command }
    }

    suspend fun close() {
        closed = true
    }
}

/** The omni coordinator on virtual time, with fake catalog, account and audio. */
class OmniHarness(
    private val test: TestScope,
    timing: VoiceCallTiming = VoiceCallTiming(rotateAfter = 3_000.0, forceRotateAfter = 3_500.0, retryDelays = listOf(0.01, 0.01, 0.01)),
) {
    private val lock = Any()
    private val opened = mutableListOf<FakeOmniSocket>()
    val sockets: List<FakeOmniSocket> get() = synchronized(lock) { opened.toList() }
    private val openedChannel = Channel<FakeOmniSocket>(Channel.UNLIMITED)
    private val captureChannel = Channel<ByteArray>(Channel.UNLIMITED)
    private val audioChannel = Channel<VoiceAudioEvent>(Channel.UNLIMITED)
    @Volatile var flushes = 0
    @Volatile var enqueues = 0
    @Volatile var audioStopped = 0
    @Volatile var muted: Boolean? = null
    @Volatile var resumedWith: String? = null
    @Volatile var createdRequests = 0
    @Volatile var entitlementAnswer: RhoVoiceEntitlement? = RhoVoiceEntitlement(allowed = true)
    /** When set, the next session create parks until the test releases it. */
    @Volatile var createGate: CompletableDeferred<Unit>? = null
    /** When set, a retarget command parks in its send until the test releases it. */
    @Volatile var retargetSendGate: CompletableDeferred<Unit>? = null

    val server = OpenCodeServer(url = "http://localhost:4096", username = "", password = "")

    private val values: DependencyValues = DependencyValues.testing().update {
        this[Clock] = test.virtualClock()
        this[DateClient] = test.virtualDate()
    }
    private val diagnostics = VoiceCallDiagnostics(recordMark = { }, recordSocketEvent = { })
    val coordinator: RhoOmniCallCoordinator = DependencyValues.withValues(values) {
        RhoOmniCallCoordinator(
            timing = timing,
            diagnostics = diagnostics,
            dispatcher = StandardTestDispatcher(test.testScheduler),
        )
    }

    suspend fun nextOpened(): FakeOmniSocket = openedChannel.receive()

    fun audioEvent(event: VoiceAudioEvent) {
        audioChannel.trySend(event)
    }

    fun omniConfig(
        instructions: String = "Be brief.",
        omni: RhoOmniOptions = RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_1", voice = "rho-calm"),
    ): RealtimeSessionConfig = RealtimeSessionConfig(
        engine = VoiceEngine.rhobearOmni,
        model = "",
        voice = CallVoice.default,
        instructions = instructions,
        tools = listOf(RealtimeFunctionTool("delegate", "Hand work to a session", RealtimeJSONs.obj())),
        serverVoice = server,
        provider = ServerVoiceProvider.rhobearOmni,
        omni = omni,
    )

    private val catalog = RhoVoiceCatalogClient(
        checkSupport = { ServerVoiceSupport.supported },
        models = { listOf(RhoVoiceModel(id = "omni-alpha", available = true)) },
        voices = { listOf(RhoVoice(id = "rho-calm", available = true)) },
        createSession = { _, request ->
            synchronized(lock) { createdRequests += 1 }
            createGate?.await()
            assertNull(request.model)
            RhoVoiceSession("vs_${sockets.size + 1}", RhoOmniTarget("wss://test.local/voice", "tok"), null)
        },
        resumeSession = { _, voiceSessionID ->
            resumedWith = voiceSessionID
            RhoVoiceSession(voiceSessionID, RhoOmniTarget("wss://test.local/voice", "tok"), null)
        },
        endSession = { _, _ -> },
    )

    private val account = RhoAccountClient(entitlement = { entitlementAnswer })

    suspend fun start(config: RealtimeSessionConfig = omniConfig()): Flow<VoiceCallEvent> {
        val client = RhoOmniClient { target, omniConfig ->
            // The coordinator numbers sockets in open order; the fake mirrors that
            // so tests can match a fake socket to its lifecycle slot.
            val socket = synchronized(lock) {
                FakeOmniSocket(target, omniConfig, id = opened.size).also { opened += it }
            }
            openedChannel.trySend(socket)
            RhoOmniConnection(
                events = socket.events,
                send = { command ->
                    yield()
                    if (command is RhoOmniCommand.Retarget) retargetSendGate?.await()
                    socket.send(command)
                },
                close = { socket.close() },
            )
        }
        val audio = VoiceAudioClient(start = {
            VoiceAudioSession(
                capture = captureChannel.consumeAsFlow(),
                events = audioChannel.consumeAsFlow(),
                enqueue = { _, _ -> enqueues += 1 },
                flush = { flushes += 1; 0 },
                setMuted = { muted = it },
                stop = { audioStopped += 1 },
            )
        })
        return coordinator.start(config, client, catalog, account, audio)
    }
}

/** The harness runs the coordinator on virtual time (`VoiceLiveTestSupport.kt`). */
class RhoOmniCoordinatorTests {
    private suspend fun TestScope.connected(harness: OmniHarness): Pair<EventIterator, FakeOmniSocket> {
        val events = EventIterator(harness.start(), backgroundScope)
        val socket = harness.nextOpened()
        socket.yieldEvent(RhoOmniServerEvent.SessionStarted("vs_1", "voice_1", expiresAt = null))
        assertEquals(VoiceCallEvent.Connected, events.next())
        return events to socket
    }

    @Test fun sessionStartCarriesBrainTargetVoiceInstructionsAndTools() = runTest {
        val harness = OmniHarness(this)
        val events = EventIterator(harness.start(), backgroundScope)
        val socket = harness.nextOpened()
        assertEquals(RhoOmniBrain.openrhoSession, socket.config.brain)
        assertEquals("ses_1", socket.config.targetSessionID)
        assertEquals("rho-calm", socket.config.voice)
        assertNull(socket.config.model)
        assertEquals("Be brief.", socket.config.instructions)
        assertEquals(listOf("delegate"), socket.config.tools.map { it.name })
        socket.yieldEvent(RhoOmniServerEvent.SessionStarted("vs_1", "voice_1", expiresAt = null))
        assertEquals(VoiceCallEvent.Connected, events.next())
        events.job.cancel()
    }

    @Test fun transcriptRevisionsKeepFullFinalTextAndIgnoreStaleRevisions() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(RhoOmniServerEvent.InputTranscript("u_1", revision = 1, text = "hel", final = false, startMs = null, endMs = null))
        assertEquals(VoiceCallEvent.UserTranscript("u_1", "hel", final = false), events.next())
        socket.yieldEvent(RhoOmniServerEvent.InputTranscript("u_1", revision = 2, text = "hello", final = false, startMs = null, endMs = null))
        assertEquals(VoiceCallEvent.UserTranscript("u_1", "lo", final = false), events.next())
        socket.yieldEvent(RhoOmniServerEvent.InputTranscript("u_1", revision = 1, text = "stale", final = false, startMs = null, endMs = null))
        socket.yieldEvent(RhoOmniServerEvent.InputTranscript("u_1", revision = 3, text = "hello world", final = true, startMs = null, endMs = null))
        assertEquals(VoiceCallEvent.UserTranscript("u_1", "hello world", final = true), events.next())
        events.job.cancel()
    }

    @Test fun theVoiceReducerCaptionKeepsTheWholeFinalTranscript() {
        val feature = VoiceFeature()
        val state = VoiceFeature.State(
            target = VoiceWorkTarget(server = OpenCodeServer(url = "http://localhost:4096", username = "", password = ""), sessionID = "ses_1", directory = "/project"),
            sessionTitle = "Session",
            tail = VoiceTranscriptTail(),
        )
        val partial = feature.reduce(
            state,
            VoiceFeature.Action.CallEvent(VoiceCallEvent.UserTranscript("u_1", "hel", final = false)),
        ).state
        val finished = feature.reduce(
            partial,
            VoiceFeature.Action.CallEvent(VoiceCallEvent.UserTranscript("u_1", "hello world", final = true)),
        ).state

        assertEquals(listOf("hello world"), finished.captions.map { it.text })
        assertEquals(listOf("user: hello world"), finished.tail.lines)
    }

    @Test fun aNonPrefixCorrectionStillEmitsTheWholeFinalTranscript() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(RhoOmniServerEvent.InputTranscript("u_1", revision = 1, text = "hello there", final = false, startMs = null, endMs = null))
        assertEquals(VoiceCallEvent.UserTranscript("u_1", "hello there", final = false), events.next())
        socket.yieldEvent(RhoOmniServerEvent.InputTranscript("u_1", revision = 2, text = "goodbye", final = true, startMs = null, endMs = null))
        assertEquals(VoiceCallEvent.UserTranscript("u_1", "goodbye", final = true), events.next())
        events.job.cancel()
    }

    @Test fun assistantLifecycleAccumulatesTextAndSchedulesPlayback() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(RhoOmniServerEvent.ResponseStarted("resp_1"))
        socket.yieldEvent(RhoOmniServerEvent.OutputTranscriptDelta("resp_1", "Hi"))
        assertEquals(VoiceCallEvent.AssistantDelta("resp_1", "Hi"), events.next())
        socket.yieldEvent(RhoOmniServerEvent.OutputAudio("resp_1", sequence = 0, pcm = byteArrayOf(1, 2, 3, 4)))
        assertTrue(harness.waitFor { enqueues == 1 })
        socket.yieldEvent(RhoOmniServerEvent.OutputTranscriptDelta("resp_1", " there"))
        assertEquals(VoiceCallEvent.AssistantDelta("resp_1", " there"), events.next())
        socket.yieldEvent(RhoOmniServerEvent.ResponseDone("resp_1", "completed", audibleDurationMs = 900))
        assertEquals(VoiceCallEvent.AssistantDone("resp_1", "Hi there"), events.next())
        harness.audioEvent(VoiceAudioEvent.playbackDrained)
        assertEquals(VoiceCallEvent.AssistantPlaybackFinished, events.next())
        events.job.cancel()
    }

    @Test fun functionCallRidesOutAndItsOutputReturnsWithTheSameCallID() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(
            RhoOmniServerEvent.FunctionCall("call_1", "resp_1", "delegate", RealtimeJSONs.obj("instruction" to RealtimeJSONs.string("open it"))),
        )
        val call = events.next()
        assertEquals(
            VoiceCallEvent.FunctionCall("call_1", "delegate", RealtimeJSONs.obj("instruction" to RealtimeJSONs.string("open it"))),
            call,
        )
        harness.coordinator.completeFunction("call_1", """{"status":"done"}""")
        harness.coordinator.completeFunction("call_unknown", """{"status":"lost"}""")
        assertTrue(harness.waitFor { socket.commands.any { it is RhoOmniCommand.FunctionOutput } })
        val outputs = socket.commands.filterIsInstance<RhoOmniCommand.FunctionOutput>()
        assertEquals(1, outputs.size)
        assertEquals(RhoOmniCommand.FunctionOutput("call_1", """{"status":"done"}"""), outputs.first())
        events.job.cancel()
    }

    @Test fun bargeInInterruptsTheSpeakingResponseAndFlushesAudio() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(RhoOmniServerEvent.ResponseStarted("resp_1"))
        socket.yieldEvent(RhoOmniServerEvent.OutputAudio("resp_1", sequence = 0, pcm = byteArrayOf(1, 2)))
        assertTrue(harness.waitFor { enqueues == 1 })
        socket.yieldEvent(RhoOmniServerEvent.SpeechStarted)
        assertEquals(VoiceCallEvent.UserSpeechStarted, events.next())
        assertTrue(harness.waitFor { socket.commands.any { it is RhoOmniCommand.InterruptResponse } })
        assertEquals(RhoOmniCommand.InterruptResponse("resp_1", 0), socket.commands.filterIsInstance<RhoOmniCommand.InterruptResponse>().first())
        assertEquals(1, harness.flushes)
        // Late audio for the interrupted response is dropped; its done still closes the turn.
        socket.yieldEvent(RhoOmniServerEvent.OutputAudio("resp_1", sequence = 1, pcm = byteArrayOf(5, 6)))
        socket.yieldEvent(RhoOmniServerEvent.ResponseDone("resp_1", "interrupted", audibleDurationMs = 200))
        assertEquals(VoiceCallEvent.AssistantDone("resp_1", ""), events.next())
        assertEquals(1, harness.enqueues)
        events.job.cancel()
    }

    @Test fun muteCommitsTheTurnAndUnmuteReopensInput() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(RhoOmniServerEvent.SpeechStarted)
        assertEquals(VoiceCallEvent.UserSpeechStarted, events.next())
        harness.coordinator.setMuted(true)
        harness.coordinator.setMuted(false)
        assertTrue(harness.waitFor { socket.commands.any { it is RhoOmniCommand.UnmuteInput } })
        assertTrue(socket.commands.any { it is RhoOmniCommand.MuteInput })
        assertTrue(socket.commands.any { it is RhoOmniCommand.CommitAudio })
        assertEquals(false, harness.muted)
        events.job.cancel()
    }

    @Test fun anExplicitEntitlementDenialBlocksBeforeASocketOpens() = runTest {
        val harness = OmniHarness(this)
        harness.entitlementAnswer = RhoVoiceEntitlement(allowed = false, plan = "free", renewURL = "https://account.example/renew")
        try {
            harness.start()
            fail("The denial must stop the call before any socket opens")
        } catch (error: RhoVoiceError.EntitlementBlocked) {
            assertTrue(error.message!!.contains("https://account.example/renew"))
        }
        assertTrue(harness.sockets.isEmpty())
        assertEquals(1, harness.audioStopped)
    }

    @Test fun aRecoverableCloseResumesTheSameVoiceSession() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(RhoOmniServerEvent.SessionClosed("expired", recoverable = true))
        assertEquals(VoiceCallEvent.Reconnecting, events.next())
        val resumed = harness.nextOpened()
        assertEquals("vs_1", harness.resumedWith)
        resumed.yieldEvent(RhoOmniServerEvent.SessionStarted("vs_1", "voice_1", expiresAt = null))
        assertEquals(VoiceCallEvent.Reconnected, events.next())
        events.job.cancel()
    }

    @Test fun instructionsAndRetargetRideTheirCommands() = runTest {
        val harness = OmniHarness(this)
        val (events, _) = connected(harness)
        harness.coordinator.updateInstructions("full instructions", "delta")
        harness.coordinator.retarget(RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_2", voice = "rho-calm"))
        val socket = harness.sockets.first()
        assertTrue(harness.waitFor { socket.commands.any { it is RhoOmniCommand.Retarget } })
        assertTrue(socket.commands.contains(RhoOmniCommand.SessionUpdate("full instructions")))
        assertTrue(socket.commands.contains(RhoOmniCommand.AppendInstructions("delta")))
        assertTrue(socket.commands.contains(RhoOmniCommand.Retarget(RhoOmniBrain.openrhoSession, "ses_2")))
        assertFalse(socket.commands.contains(RhoOmniCommand.Retarget(RhoOmniBrain.openrhoSession, "ses_1")))
        socket.yieldEvent(RhoOmniServerEvent.SessionClosed("expired", recoverable = true))
        assertEquals(VoiceCallEvent.Reconnecting, events.next())
        assertEquals("ses_2", harness.nextOpened().config.targetSessionID)
        events.job.cancel()
    }

    @Test fun aRetargetToADraftSendsTheDetachCommandAndReconnectsUnbound() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        harness.coordinator.retarget(RhoOmniOptions(brain = RhoOmniBrain.conversation, targetSessionID = null, voice = "rho-calm"))
        assertTrue(harness.waitFor { socket.commands.any { it is RhoOmniCommand.Retarget } })
        assertEquals(
            listOf(RhoOmniCommand.Retarget(RhoOmniBrain.conversation, targetSessionID = null)),
            socket.commands.filterIsInstance<RhoOmniCommand.Retarget>(),
        )
        socket.yieldEvent(RhoOmniServerEvent.SessionClosed("expired", recoverable = true))
        assertEquals(VoiceCallEvent.Reconnecting, events.next())
        val reconnected = harness.nextOpened()
        assertEquals(RhoOmniBrain.conversation, reconnected.config.brain)
        assertNull(reconnected.config.targetSessionID)
        events.job.cancel()
    }

    /** A prepared standby must never resurrect the target the call left. */
    private fun standbyTiming() = VoiceCallTiming(rotateAfter = 0.05, forceRotateAfter = 3_500.0, retryDelays = listOf(0.01))

    @Test fun aRetargetReseedsAPreparedStandbySoThePromotionCarriesTheNewTarget() = runTest {
        val harness = OmniHarness(this, timing = standbyTiming())
        val (events, active) = connected(harness)
        // A delegation keeps the voluntary swap gated, so a ready standby waits.
        active.yieldEvent(RhoOmniServerEvent.FunctionCall("call_1", "resp_1", "delegate", RealtimeJSONs.obj()))
        assertEquals(
            VoiceCallEvent.FunctionCall("call_1", "delegate", RealtimeJSONs.obj()),
            events.next(),
        )
        testScheduler.advanceTimeBy(100)
        testScheduler.runCurrent()
        val stale = harness.nextOpened()
        assertEquals("ses_1", stale.config.targetSessionID)
        stale.yieldEvent(RhoOmniServerEvent.SessionStarted("vs_2", "voice_2", expiresAt = null))

        // The typed retarget drops the stale standby and reseeds rotation.
        harness.coordinator.retarget(RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_B", voice = "rho-calm"))
        assertTrue(harness.waitFor { stale.closed })

        testScheduler.advanceTimeBy(100)
        testScheduler.runCurrent()
        val fresh = harness.nextOpened()
        assertEquals("The reseeded standby opens with the new target", "ses_B", fresh.config.targetSessionID)
        fresh.yieldEvent(RhoOmniServerEvent.SessionStarted("vs_3", "voice_3", expiresAt = null))

        // The active socket is lost; the promotion must answer from B, never
        // resurrect A. The reseeded standby's own config carried B before any
        // audio or delegation output rode it.
        active.finish(NetworkConnectionLost())
        assertTrue(harness.waitFor { harness.coordinator.lifecycle.active?.id == fresh.id })
        assertEquals("ses_B", fresh.config.targetSessionID)
        assertTrue(fresh.commands.none { it is RhoOmniCommand.Retarget && it.targetSessionID != "ses_B" })
        harness.coordinator.forwardCapture(byteArrayOf(1, 2, 3, 4))
        assertTrue(harness.waitFor { fresh.commands.any { it is RhoOmniCommand.AppendAudio } })
        harness.coordinator.completeFunction("call_1", """{"status":"done"}""")
        assertTrue(harness.waitFor { fresh.commands.any { it is RhoOmniCommand.AppendInstructions } })
        events.job.cancel()
    }

    @Test fun aRetargetDuringPreparationLeavesTheStaleStandbyUnpromoted() = runTest {
        val harness = OmniHarness(this, timing = standbyTiming())
        val (events, active) = connected(harness)
        active.yieldEvent(RhoOmniServerEvent.FunctionCall("call_1", "resp_1", "delegate", RealtimeJSONs.obj()))
        assertEquals(
            VoiceCallEvent.FunctionCall("call_1", "delegate", RealtimeJSONs.obj()),
            events.next(),
        )
        // The rotation's standby is still negotiating when the target changes.
        val gate = CompletableDeferred<Unit>()
        harness.createGate = gate
        testScheduler.advanceTimeBy(100)
        testScheduler.runCurrent()
        harness.coordinator.retarget(RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_B", voice = "rho-calm"))
        gate.complete(Unit)
        testScheduler.advanceTimeBy(100)
        testScheduler.runCurrent()

        val stale = harness.nextOpened()
        assertEquals("The parked preparation still opened on the old target", "ses_1", stale.config.targetSessionID)
        stale.yieldEvent(RhoOmniServerEvent.SessionStarted("vs_2", "voice_2", expiresAt = null))
        assertTrue("The stale standby is discarded, never promoted", harness.waitFor { stale.closed })

        val fresh = harness.nextOpened()
        assertEquals("ses_B", fresh.config.targetSessionID)
        fresh.yieldEvent(RhoOmniServerEvent.SessionStarted("vs_3", "voice_3", expiresAt = null))

        // The call loses its active socket; only the standby prepared on B may answer.
        active.finish(NetworkConnectionLost())
        assertTrue(harness.waitFor { harness.coordinator.lifecycle.active?.id == fresh.id })
        harness.coordinator.forwardCapture(byteArrayOf(1, 2))
        assertTrue(harness.waitFor { fresh.commands.any { it is RhoOmniCommand.AppendAudio } })
        harness.coordinator.completeFunction("call_1", """{"status":"done"}""")
        assertTrue(harness.waitFor { fresh.commands.any { it is RhoOmniCommand.AppendInstructions } })
        assertTrue(fresh.commands.none { it is RhoOmniCommand.Retarget && it.targetSessionID == "ses_1" })
        events.job.cancel()
    }

    @Test fun aLossWhileTheRetargetSendIsBlockedNeverPromotesTheStandbyItLeft() = runTest {
        val harness = OmniHarness(this, timing = standbyTiming())
        val (events, active) = connected(harness)
        active.yieldEvent(RhoOmniServerEvent.FunctionCall("call_1", "resp_1", "delegate", RealtimeJSONs.obj()))
        assertEquals(VoiceCallEvent.FunctionCall("call_1", "delegate", RealtimeJSONs.obj()), events.next())
        testScheduler.advanceTimeBy(100)
        testScheduler.runCurrent()
        val stale = harness.nextOpened()
        assertEquals("ses_1", stale.config.targetSessionID)
        stale.yieldEvent(RhoOmniServerEvent.SessionStarted("vs_2", "voice_2", expiresAt = null))
        testScheduler.runCurrent()

        // The retarget's control send on the active socket parks.
        val gate = CompletableDeferred<Unit>()
        harness.retargetSendGate = gate
        val retarget = backgroundScope.launch {
            harness.coordinator.retarget(RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_B", voice = "rho-calm"))
        }
        testScheduler.runCurrent()
        assertTrue("The stale standby is dropped before the first suspension", stale.closed)

        // The active socket drops while the send is parked: nothing on ses_1 may take over.
        active.finish(NetworkConnectionLost())
        assertTrue(harness.waitFor { harness.coordinator.lifecycle.active.let { it != null && it.id != active.id } })
        val now = harness.sockets.single { it.id == harness.coordinator.lifecycle.active?.id }
        assertEquals("The call answers from the new target", "ses_B", now.config.targetSessionID)
        gate.complete(Unit)
        retarget.join()
        assertTrue("No socket opened after the move carries the old target",
            harness.sockets.none { it.id != active.id && it.id != stale.id && it.config.targetSessionID == "ses_1" })
        events.job.cancel()
    }

    @Test fun aRetargetDuringAReconnectAttachesOnlyASocketOnTheNewTarget() = runTest {
        val harness = OmniHarness(this)
        val (events, active) = connected(harness)
        // The reconnect's session create parks while the user moves the call.
        val gate = CompletableDeferred<Unit>()
        harness.createGate = gate
        active.finish(NetworkConnectionLost())
        assertEquals(VoiceCallEvent.Reconnecting, events.next())
        testScheduler.advanceTimeBy(100)
        testScheduler.runCurrent()
        assertNull(harness.coordinator.lifecycle.active)
        harness.coordinator.retarget(RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_B", voice = "rho-calm"))
        gate.complete(Unit)

        val stale = harness.nextOpened()
        assertEquals("The parked reconnect opened on the old target", "ses_1", stale.config.targetSessionID)
        assertTrue("It is discarded, never attached", harness.waitFor { stale.closed })
        val fresh = harness.nextOpened()
        assertEquals("ses_B", fresh.config.targetSessionID)
        assertTrue(harness.waitFor { harness.coordinator.lifecycle.active?.id == fresh.id })
        harness.coordinator.forwardCapture(byteArrayOf(1, 2))
        assertTrue(harness.waitFor { fresh.commands.any { it is RhoOmniCommand.AppendAudio } })
        assertTrue(stale.commands.none { it is RhoOmniCommand.AppendAudio })
        events.job.cancel()
    }

    @Test fun progressAndWarningsStayOutOfTheEventStream() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(RhoOmniServerEvent.FunctionProgress("call_1", "Opening"))
        socket.yieldEvent(RhoOmniServerEvent.SessionWarning("audio_backlog", "Input audio is backing up"))
        // The next emitted event is the speech that follows: nothing came between.
        socket.yieldEvent(RhoOmniServerEvent.SpeechStarted)
        assertEquals(VoiceCallEvent.UserSpeechStarted, events.next())
        events.job.cancel()
    }

    @Test fun anUnrecoverableCloseEndsTheCallWithTheReason() = runTest {
        val harness = OmniHarness(this)
        val (events, socket) = connected(harness)
        socket.yieldEvent(RhoOmniServerEvent.SessionClosed("content_policy", recoverable = false))
        val error = events.next()
        assertTrue(error is VoiceCallEvent.ServiceError)
        assertTrue((error as VoiceCallEvent.ServiceError).message.contains("content_policy"))
        // The stream then fails with the reason, so a stuck UI never waits forever.
        try {
            events.next()
            fail("A finished call's stream throws why it ended")
        } catch (ended: RealtimeClientError.Closed) {
            assertTrue(ended.message!!.contains("content_policy"))
        }
        events.job.cancel()
    }

    private suspend fun OmniHarness.waitFor(condition: OmniHarness.() -> Boolean): Boolean =
        waitUntil { condition() }
}
