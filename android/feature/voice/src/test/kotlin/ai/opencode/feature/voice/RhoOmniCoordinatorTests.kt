// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.DependencyValues
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A room the test speaks for. */
class FakeOmniRoom(val session: RhoVoiceSession) {
    private val happened = Channel<RhoOmniServerEvent>(Channel.UNLIMITED)
    val events: Flow<RhoOmniServerEvent> = happened.consumeAsFlow()
    val commands = mutableListOf<RhoOmniCommand>()
    var closed = false

    fun happens(event: RhoOmniServerEvent) { happened.trySend(event) }
}

/** The omni call on virtual time, with a fake account, room and sound. */
class OmniHarness(private val test: TestScope) {
    val rooms = mutableListOf<FakeOmniRoom>()
    private val opened = Channel<FakeOmniRoom>(Channel.UNLIMITED)
    val requests = mutableListOf<RhoVoiceSessionRequest>()
    val resumed = mutableListOf<String>()
    val ended = mutableListOf<String>()
    var resumeError: Exception? = null
    var createError: Exception? = null

    private val values = DependencyValues.testing().update {
        this[Clock] = test.virtualClock()
        this[DateClient] = test.virtualDate()
    }
    val coordinator: RhoOmniCallCoordinator = DependencyValues.withValues(values) {
        RhoOmniCallCoordinator(
            timing = VoiceCallTiming(rotateAfter = 3_000.0, forceRotateAfter = 3_500.0, retryDelays = listOf(0.01, 0.01, 0.01)),
            diagnostics = VoiceCallDiagnostics(recordMark = { }, recordSocketEvent = { }),
            dispatcher = StandardTestDispatcher(test.testScheduler),
        )
    }

    suspend fun nextRoom(): FakeOmniRoom = opened.receive()

    private val catalog = RhoVoiceCatalogClient(
        models = { null },
        voices = { null },
        createSession = { request ->
            createError?.let { throw it }
            requests += request
            RhoVoiceSession("call_${requests.size}", "wss://room.test", "tok")
        },
        resumeSession = { id ->
            resumed += id
            resumeError?.let { throw it }
            RhoVoiceSession(id, "wss://room.test", "tok again")
        },
        endSession = { ended += it },
    )

    suspend fun start(): Flow<VoiceCallEvent> = coordinator.start(
        RealtimeSessionConfig(engine = VoiceEngine.rhobearOmni, model = "", instructions = "", tools = emptyList(), omni = RhoOmniOptions(voice = "alba")),
        RhoOmniClient { session ->
            val room = FakeOmniRoom(session).also { rooms += it; opened.trySend(it) }
            RhoOmniConnection(events = room.events, send = { room.commands += it }, close = { room.closed = true })
        },
        catalog,
        VoiceAudioClient(start = {
            VoiceAudioSession(
                capture = Channel<ByteArray>().consumeAsFlow(), events = Channel<VoiceAudioEvent>().consumeAsFlow(),
                enqueue = { _, _ -> }, flush = { 0 }, setMuted = { }, stop = { },
            )
        }),
    )
}

/** Rho's side owns the turns; the phone turns the room into the call's events and joins again when the line is gone. */
class RhoOmniCoordinatorTests {
    private suspend fun TestScope.connected(harness: OmniHarness): Pair<EventIterator, FakeOmniRoom> {
        val events = EventIterator(harness.start(), backgroundScope)
        val room = harness.nextRoom()
        room.happens(RhoOmniServerEvent.SessionStarted)
        assertEquals(VoiceCallEvent.Connected, events.next())
        return events to room
    }

    @Test fun aCallAsksForTheVoiceAndOffersTheChats() = runTest {
        val harness = OmniHarness(this)
        connected(harness)
        assertEquals(listOf(RhoVoiceSessionRequest(voice = "alba", tools = RhoOmniChats.methods)), harness.requests)
        assertEquals("tok", harness.rooms.single().session.token)
        harness.coordinator.end()
        assertTrue(harness.rooms.single().closed)
        assertEquals(listOf("call_1"), harness.ended)
    }

    @Test fun thePersonsWordsComeWholeAndAreShownOnce() = runTest {
        val (events, room) = connected(OmniHarness(this))
        room.happens(RhoOmniServerEvent.InputTranscript("s1", "What is", final = false))
        room.happens(RhoOmniServerEvent.InputTranscript("s1", "What is the roof", final = false))
        room.happens(RhoOmniServerEvent.InputTranscript("s1", "What is the roof chat doing?", final = true))
        assertEquals(VoiceCallEvent.UserSpeechStarted, events.next())
        assertEquals(VoiceCallEvent.UserTranscript("s1", "What is", false), events.next())
        assertEquals(VoiceCallEvent.UserTranscript("s1", " the roof", false), events.next())
        assertEquals(VoiceCallEvent.UserTranscript("s1", "What is the roof chat doing?", true), events.next())
        room.happens(RhoOmniServerEvent.OutputTranscriptDelta("r1", "It compares "))
        room.happens(RhoOmniServerEvent.OutputTranscriptDelta("r1", "two quotes."))
        room.happens(RhoOmniServerEvent.ResponseDone("r1"))
        assertEquals(VoiceCallEvent.AssistantDelta("r1", "It compares "), events.next())
        assertEquals(VoiceCallEvent.AssistantDelta("r1", "two quotes."), events.next())
        assertEquals(VoiceCallEvent.AssistantDone("r1", "It compares two quotes."), events.next())
    }

    @Test fun rhosQuestionIsAnsweredOnceAndAChatsAnswerReachesHim() = runTest {
        val harness = OmniHarness(this)
        val (events, room) = connected(harness)
        val question = RhoOmniServerEvent.FunctionCall("rpc_1", "chats.list", RealtimeJSONs.obj())
        room.happens(question)
        assertEquals(VoiceCallEvent.FunctionCall("rpc_1", "chats.list", RealtimeJSONs.obj()), events.next())
        harness.coordinator.completeFunction("rpc_1", "[]")
        harness.coordinator.completeFunction("rpc_1", "")
        harness.coordinator.chatAnswered("a", "Roof", "The cheaper one is in.")
        harness.coordinator.setMuted(true)
        assertEquals(
            listOf(RhoOmniCommand.FunctionOutput("rpc_1", "[]"), RhoOmniCommand.ChatAnswered("a", "Roof", "The cheaper one is in."), RhoOmniCommand.MuteInput),
            room.commands,
        )
    }

    @Test fun rhoHangingUpEndsTheCallWithoutAnError() = runTest {
        val harness = OmniHarness(this)
        val (events, room) = connected(harness)
        room.happens(RhoOmniServerEvent.SessionClosed("ROOM_DELETED", recoverable = false))
        assertNull(events.next())
        assertTrue(harness.resumed.isEmpty())
    }

    @Test fun aLostLineComesBackToTheSameCall() = runTest {
        val harness = OmniHarness(this)
        val (events, room) = connected(harness)
        room.happens(RhoOmniServerEvent.SessionClosed("SIGNAL_CLOSE", recoverable = true))
        assertEquals(VoiceCallEvent.Reconnecting, events.next())
        val again = harness.nextRoom()
        assertEquals("tok again", again.session.token)
        again.happens(RhoOmniServerEvent.SessionStarted)
        assertEquals(VoiceCallEvent.Reconnected, events.next())
        assertEquals(listOf("call_1"), harness.resumed)
        assertEquals("No second call was opened", 1, harness.requests.size)
        assertTrue(room.closed)
    }

    @Test fun aCallThatEndedWhileThePhoneWasAwayIsOverNotBroken() = runTest {
        val harness = OmniHarness(this)
        val (events, room) = connected(harness)
        harness.resumeError = RhoVoiceError.Rejected(410, "This call is over.")
        room.happens(RhoOmniServerEvent.SessionClosed("SIGNAL_CLOSE", recoverable = true))
        assertEquals(VoiceCallEvent.Reconnecting, events.next())
        assertNull(events.next())
        assertEquals("Asked once", listOf("call_1"), harness.resumed)
    }

    @Test fun aRefusalIsSaidInRhobearsOwnWords() = runTest {
        val harness = OmniHarness(this)
        harness.createError = RhoVoiceError.Rejected(402, "Your credit is used up.")
        val said = try {
            EventIterator(harness.start(), backgroundScope).next()
            null
        } catch (error: RhoVoiceError.Rejected) {
            error.message
        }
        assertEquals("Your credit is used up.", said)
    }
}
