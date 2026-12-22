// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.int
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

/**
 * The rhobear-omni wire contract (OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md §4):
 * commands and events between the app and a paired server's omni voice route.
 */
class RhoOmniProtocolTests {
    private fun json(text: String): RealtimeJSON = VoiceWireJson.parseToJsonElement(text)
    private fun decode(bytes: ByteArray): RealtimeJSON = VoiceWireJson.parseToJsonElement(bytes.decodeToString())
    private val RealtimeJSON?.str: String? get() = this?.stringValue

    @Test fun sessionStartCarriesEngineBrainTransportAndAudio() {
        val config = RhoOmniSessionConfig(
            brain = RhoOmniBrain.openrhoSession,
            targetSessionID = "ses_123",
            model = "omni-model-from-catalog",
            voice = "rho-voice-from-catalog",
            instructions = "Be brief.",
            tools = listOf(
                RealtimeFunctionTool("delegate", "Hand work to a session", RealtimeJSONs.obj("type" to RealtimeJSONs.string("object"))),
            ),
        )
        val command = decode(RhoOmniCommand.SessionStart(config).encoded())
        assertEquals("session.start", command["type"].str)
        assertEquals("rhobear-omni", command["engine"].str)
        assertEquals("websocket", command["transport"].str)
        assertEquals("openrho-session", command["brain"]!!["type"].str)
        assertEquals("ses_123", command["brain"]!!["targetSessionID"].str)
        assertEquals("omni-model-from-catalog", command["model"].str)
        assertEquals("rho-voice-from-catalog", command["voice"].str)
        assertEquals("Be brief.", command["instructions"].str)
        assertEquals("audio/pcm", command["audio"]!!["input"]!!["type"].str)
        assertEquals(24_000, (command["audio"]!!["input"]!!["rate"] as JsonPrimitive).int)
        assertEquals("audio/pcm", command["audio"]!!["output"]!!["type"].str)
        assertEquals(24_000, (command["audio"]!!["output"]!!["rate"] as JsonPrimitive).int)
        val tools = command["tools"] as kotlinx.serialization.json.JsonArray
        assertEquals(1, tools.size)
        assertEquals("delegate", tools[0]["name"].str)
    }

    @Test fun conversationBrainOmitsTheTargetAndNullOptionsAreLeftOut() {
        val config = RhoOmniSessionConfig(instructions = "Hi")
        val command = decode(RhoOmniCommand.SessionStart(config).encoded())
        assertEquals("conversation", command["brain"]!!["type"].str)
        assertNull(command["brain"]!!["targetSessionID"])
        assertNull(command["model"])
        assertNull(command["voice"])
        assertTrue(command["tools"] is kotlinx.serialization.json.JsonArray)
        assertEquals(0, (command["tools"] as kotlinx.serialization.json.JsonArray).size)
    }

    @Test fun appendAudioEncodesBase64() {
        val command = decode(RhoOmniCommand.AppendAudio(byteArrayOf(1, 2, 3, 4)).encoded())
        assertEquals("input_audio.append", command["type"].str)
        assertEquals("AQIDBA==", command["audio"].str)
    }

    @Test fun interruptCarriesAudibleDurationAndAnOptionalResponse() {
        val bare = decode(RhoOmniCommand.InterruptResponse(responseID = null, audibleDurationMs = 240).encoded())
        assertEquals("response.interrupt", bare["type"].str)
        assertNull(bare["responseID"])
        assertEquals(240, (bare["audibleDurationMs"] as JsonPrimitive).int)
        val targeted = decode(RhoOmniCommand.InterruptResponse(responseID = "resp_1", audibleDurationMs = 0).encoded())
        assertEquals("resp_1", targeted["responseID"].str)
    }

    @Test fun functionOutputAndSessionCommandsKeepTheirShapes() {
        val output = decode(RhoOmniCommand.FunctionOutput("call_1", "{\"status\":\"done\"}").encoded())
        assertEquals("function.output", output["type"].str)
        assertEquals("call_1", output["callID"].str)
        assertEquals("{\"status\":\"done\"}", output["output"].str)
        val update = decode(RhoOmniCommand.SessionUpdate("new instructions").encoded())
        assertEquals("session.update", update["type"].str)
        assertEquals("new instructions", update["instructions"].str)
        val append = decode(RhoOmniCommand.AppendInstructions("delta").encoded())
        assertEquals("instructions.append", append["type"].str)
        assertEquals("delta", append["content"].str)
        val retarget = decode(RhoOmniCommand.Retarget(RhoOmniBrain.openrhoSession, "ses_456").encoded())
        assertEquals("session.retarget", retarget["type"].str)
        assertEquals("openrho-session", retarget["target"]!!["brain"].str)
        assertEquals("ses_456", retarget["target"]!!["sessionID"].str)
        // Moving onto a draft detaches: the brain's type carries, the session ID goes.
        val detached = decode(RhoOmniCommand.Retarget(RhoOmniBrain.conversation, null).encoded())
        assertEquals("conversation", detached["target"]!!["brain"].str)
        assertNull(detached["target"]!!["sessionID"])
        assertEquals("input_audio.mute", decode(RhoOmniCommand.MuteInput.encoded())["type"].str)
        assertEquals("input_audio.unmute", decode(RhoOmniCommand.UnmuteInput.encoded())["type"].str)
        assertEquals("input_audio.commit", decode(RhoOmniCommand.CommitAudio.encoded())["type"].str)
        assertEquals("session.close", decode(RhoOmniCommand.CloseSession.encoded())["type"].str)
    }

    @Test fun decodesSessionStarted() {
        val event = RhoOmniServerEvent.decode(
            """{"type":"session.started","sessionID":"vs_1","voiceSessionID":"voice_1","expiresAt":2000000000}""",
        )
        assertEquals(
            RhoOmniServerEvent.SessionStarted("vs_1", "voice_1", Instant.ofEpochSecond(2_000_000_000)),
            event,
        )
    }

    @Test fun decodesSpeechAndTranscripts() {
        assertEquals(RhoOmniServerEvent.SpeechStarted, RhoOmniServerEvent.decode("""{"type":"user.speech.started","utteranceID":"u_1"}"""))
        assertEquals(
            RhoOmniServerEvent.SpeechStopped("u_1"),
            RhoOmniServerEvent.decode("""{"type":"user.speech.stopped","utteranceID":"u_1"}"""),
        )
        assertEquals(
            RhoOmniServerEvent.InputTranscript("u_1", revision = 2, text = "hel", final = false, startMs = 10, endMs = 40),
            RhoOmniServerEvent.decode(
                """{"type":"user.transcript","utteranceID":"u_1","revision":2,"text":"hel","stability":0.4,"final":false,"startMs":10,"endMs":40}""",
            ),
        )
        assertEquals(
            RhoOmniServerEvent.InputTranscript("u_1", revision = 3, text = "hello", final = true, startMs = null, endMs = null),
            RhoOmniServerEvent.decode("""{"type":"user.transcript","utteranceID":"u_1","revision":3,"text":"hello","final":true}"""),
        )
    }

    @Test fun decodesAssistantLifecycleAndAudio() {
        assertEquals(
            RhoOmniServerEvent.ResponseStarted("resp_1"),
            RhoOmniServerEvent.decode("""{"type":"assistant.response.started","responseID":"resp_1"}"""),
        )
        assertEquals(
            RhoOmniServerEvent.OutputTranscriptDelta("resp_1", "Hi"),
            RhoOmniServerEvent.decode("""{"type":"assistant.transcript.delta","responseID":"resp_1","delta":"Hi"}"""),
        )
        val audio = RhoOmniServerEvent.decode(
            """{"type":"assistant.audio.delta","responseID":"resp_1","sequence":7,"chunk":"AQIDBA=="}""",
        )
        assertTrue(audio is RhoOmniServerEvent.OutputAudio)
        audio as RhoOmniServerEvent.OutputAudio
        assertEquals("resp_1", audio.responseID)
        assertEquals(7, audio.sequence)
        assertTrue(byteArrayOf(1, 2, 3, 4).contentEquals(audio.pcm))
        assertEquals(
            RhoOmniServerEvent.ResponseDone("resp_1", "completed", audibleDurationMs = 900),
            RhoOmniServerEvent.decode(
                """{"type":"assistant.response.done","responseID":"resp_1","finishReason":"completed","audibleDurationMs":900}""",
            ),
        )
    }

    @Test fun decodesFunctionCallProgressWarningClosedAndError() {
        val call = RhoOmniServerEvent.decode(
            """{"type":"function.call","callID":"call_1","responseID":"resp_1","name":"delegate","arguments":"{\"instruction\":\"open\"}"}""",
        )
        assertTrue(call is RhoOmniServerEvent.FunctionCall)
        call as RhoOmniServerEvent.FunctionCall
        assertEquals("call_1", call.callID)
        assertEquals("resp_1", call.responseID)
        assertEquals("delegate", call.name)
        assertEquals("open", call.arguments["instruction"].str)
        assertEquals(
            RhoOmniServerEvent.FunctionProgress("call_1", "Opening"),
            RhoOmniServerEvent.decode("""{"type":"function.progress","callID":"call_1","caption":"Opening"}"""),
        )
        assertEquals(
            RhoOmniServerEvent.SessionWarning("audio_backlog", "Input audio is backing up"),
            RhoOmniServerEvent.decode("""{"type":"session.warning","code":"audio_backlog","message":"Input audio is backing up"}"""),
        )
        assertEquals(
            RhoOmniServerEvent.SessionClosed("expired", recoverable = true),
            RhoOmniServerEvent.decode("""{"type":"session.closed","reason":"expired","recoverable":true}"""),
        )
        assertEquals(
            RhoOmniServerEvent.Error(message = "quota", code = "entitlement_exceeded", retryable = false),
            RhoOmniServerEvent.decode("""{"type":"error","code":"entitlement_exceeded","message":"quota","retryable":false}"""),
        )
    }

    @Test fun unknownAndMalformedFramesNeverThrow() {
        assertEquals(RhoOmniServerEvent.Ignored, RhoOmniServerEvent.decode("""{"type":"something.new","x":1}"""))
        assertEquals(
            RhoOmniServerEvent.Ignored,
            RhoOmniServerEvent.decode("""{"type":"assistant.audio.delta","responseID":"r","sequence":1,"chunk":"not base64!"}"""),
        )
        val badArguments = RhoOmniServerEvent.decode("""{"type":"function.call","callID":"c","name":"delegate","arguments":"{"}""")
        assertTrue(badArguments is RhoOmniServerEvent.FunctionCall)
        assertEquals(RealtimeJSONs.obj(), (badArguments as RhoOmniServerEvent.FunctionCall).arguments)
    }

    @Test fun responseDoneKnowsWhetherItFinishedWell() {
        assertTrue(
            (RhoOmniServerEvent.decode("""{"type":"assistant.response.done","responseID":"r","finishReason":"completed"}""")
                as RhoOmniServerEvent.ResponseDone).finishedWell,
        )
        assertFalse(
            (RhoOmniServerEvent.decode("""{"type":"assistant.response.done","responseID":"r","finishReason":"interrupted"}""")
                as RhoOmniServerEvent.ResponseDone).finishedWell,
        )
        assertFalse(
            (RhoOmniServerEvent.decode("""{"type":"assistant.response.done","responseID":"r","finishReason":"error"}""")
                as RhoOmniServerEvent.ResponseDone).finishedWell,
        )
    }
}
