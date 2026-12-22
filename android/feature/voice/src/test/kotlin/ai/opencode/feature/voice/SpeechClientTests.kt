// OpenRho origin: new test file for OpenRho's universal Listen (spec §13).
package ai.opencode.feature.voice

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SpeechClientTests {
    private fun openAPI(vararg paths: String): ByteArray {
        val body = paths.joinToString(",") { "\"$it\":{\"post\":{}}" }
        return """{"openapi":"3.0.0","paths":{$body}}""".toByteArray()
    }

    @Test fun theSpeechRouteReadsFromTheOpenAPIDocument() {
        assertEquals(
            ServerVoiceSupport.supported,
            RhoVoiceSupportDetector.support(openAPI("/v1/voice/speech"), SpeechClient.speechPath),
        )
        assertEquals(
            ServerVoiceSupport.unsupported,
            RhoVoiceSupportDetector.support(openAPI("/v1/voice/session"), SpeechClient.speechPath),
        )
        assertEquals(
            "A document that can't be read never claims support",
            ServerVoiceSupport.unknown,
            RhoVoiceSupportDetector.support("{".toByteArray(), SpeechClient.speechPath),
        )
    }

    @Test fun theSessionDetectorKeepsAnsweringTheSessionRoute() {
        assertEquals(ServerVoiceSupport.supported, RhoVoiceSupportDetector.support(openAPI("/v1/voice/session")))
        assertEquals(ServerVoiceSupport.unsupported, RhoVoiceSupportDetector.support(openAPI("/v1/voice/speech")))
    }

    @Test fun theRequestCarriesTextVoiceEngineAndModel() {
        val withAll = SpeechRequest(text = "Hello.", voiceID = "voice-1", engineID = "rhobear-omni", modelID = "omni-alpha").json.decodeToString()
        val root = VoiceWireJson.parseToJsonElement(withAll) as JsonObject
        assertEquals(JsonPrimitive("Hello."), root["text"])
        assertEquals(JsonPrimitive("voice-1"), root["voice"])
        assertEquals(JsonPrimitive("rhobear-omni"), root["engine"])
        assertEquals(JsonPrimitive("omni-alpha"), root["model"])

        val minimal = SpeechRequest(text = "Hello.", voiceID = null, engineID = null).json.decodeToString()
        val minimalRoot = VoiceWireJson.parseToJsonElement(minimal) as JsonObject
        assertEquals(JsonPrimitive("Hello."), minimalRoot["text"])
        assertNull("Nulls stay off the wire", minimalRoot["voice"])
        assertNull(minimalRoot["engine"])
        assertNull(minimalRoot["model"])
        assertTrue(minimalRoot["text"] is JsonPrimitive)
    }
}
