package ai.opencode.feature.voice

import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Test

/** Settings › Voice › Takes turns, as a Realtime call sends it. */
class VoiceTurnsTests {
    private fun sent(turns: VoiceTurns) = RealtimeSessionConfig(instructions = "Be brief.", tools = emptyList(), turns = turns)
        .sessionPayload(includeAudioFormat = false).jsonObject.getValue("audio").jsonObject.getValue("input").jsonObject.getValue("turn_detection").jsonObject

    @Test fun smartWaitsForTheFinishedSentence() {
        val sent = sent(VoiceTurns())
        assertEquals(JsonPrimitive("semantic_vad"), sent["type"])
        assertEquals(JsonPrimitive("low"), sent["eagerness"])
        assertEquals(null, sent["silence_duration_ms"])
    }

    @Test fun simpleSendsThePauseAndTheLoudness() {
        val sent = sent(VoiceTurns(VoiceTurns.Mode.simple, pause = 1200, loudness = 70))
        assertEquals(JsonPrimitive("server_vad"), sent["type"])
        assertEquals(JsonPrimitive(1200), sent["silence_duration_ms"])
        assertEquals(JsonPrimitive(0.7), sent["threshold"])
        assertEquals("cutting in always works", JsonPrimitive(true), sent["interrupt_response"])
    }

    @Test fun aSettingOutOfRangeIsBroughtBack() {
        val sent = sent(VoiceTurns(VoiceTurns.Mode.simple, pause = 9000, loudness = 5))
        assertEquals(JsonPrimitive(2000), sent["silence_duration_ms"])
        assertEquals(JsonPrimitive(0.3), sent["threshold"])
    }
}
