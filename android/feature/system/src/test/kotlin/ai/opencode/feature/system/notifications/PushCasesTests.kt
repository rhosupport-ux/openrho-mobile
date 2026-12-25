package ai.opencode.feature.system.notifications

import ai.opencode.core.testing.TestIsolationRule
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import java.util.Base64

/** The engine's own boxes (`rho/push-cases.json`) opened by the phone's code. */
class PushCasesTests {
    @get:Rule val isolation = TestIsolationRule()

    private data class Case(val text: String, val box: String)

    private val root: JsonObject = Json.parseToJsonElement(
        javaClass.getResource("/push-cases.json")!!.readText(),
    ).jsonObject
    private val ref = root["ref"]!!.jsonPrimitive.content
    private val phonePrivateKey = root["phonePrivateKey"]!!.jsonPrimitive.content
    private val serverPublicKey = root["serverPublicKey"]!!.jsonPrimitive.content
    private val cases: Map<String, Case> = root["cases"]!!.jsonObject.mapValues { (_, value) ->
        val item = value.jsonObject
        Case(item["text"]!!.jsonPrimitive.content, item["box"]!!.jsonPrimitive.content)
    }

    private fun key(): ByteArray = NotificationCrypto.sharedKey(
        privateKey = NotificationCrypto.privateKey(Base64.getDecoder().decode(phonePrivateKey)),
        publicKey = serverPublicKey,
        ref = ref,
    )

    @Test fun everyBoxOpensAsItsText() {
        val key = key()
        assertEquals(11, cases.size)
        for ((name, item) in cases) {
            val opened = NotificationCrypto.openText(item.box, ref, key)
            assertEquals(name, PushMessage.parse(item.text), PushMessage.parse(opened))
        }
    }

    @Test fun wrongKeyWrongRefAndOneChangedBitFail() {
        val key = key()
        val permission = cases.getValue("permission")
        assertFails { NotificationCrypto.openText(permission.box, ref, ByteArray(32)) }
        assertFails { NotificationCrypto.openText(permission.box, "12345678-1234-1234-1234-123456789abd", key) }
        val tampered = Base64.getDecoder().decode(permission.box)
        tampered[tampered.lastIndex] = (tampered[tampered.lastIndex].toInt() xor 1).toByte()
        assertFails { NotificationCrypto.openText(Base64.getEncoder().encodeToString(tampered), ref, key) }
    }

    private inline fun assertFails(block: () -> Unit) {
        try {
            block()
            throw AssertionError("expected a failure")
        } catch (expected: NotificationCrypto.Failure) {
            // The phone refused the box, as it must.
        } catch (expected: java.security.GeneralSecurityException) {
            // A wrong key fails the tag check.
        }
    }
}
