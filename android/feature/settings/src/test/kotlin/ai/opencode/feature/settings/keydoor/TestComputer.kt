package ai.opencode.feature.settings.keydoor

import ai.opencode.server.OpenCodeServer
import ai.opencode.server.keydoor.KeyDoorClient
import ai.opencode.server.keydoor.KeyDoorKeys
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.CompletableDeferred
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.math.BigInteger
import java.security.MessageDigest
import java.util.Base64

/** A computer behind the relay that opens its door to a phone without a camera, and works out both numbers by itself. */
internal class TestComputer {
    val key = KeyDoorKeys.fresh().publicKey
    private val nonce = KeyDoorKeys.fresh().publicKey
    val meeting = CompletableDeferred<KeyDoorClient.Meeting>()
    lateinit var sixDigits: String private set
    lateinit var fourDigits: String private set
    val wrong: String get() = if (fourDigits == "0000") "0001" else "0000"

    suspend fun meet(): KeyDoorClient.Meeting {
        val fixture = WireFixture { request ->
            if (request.path.endsWith("/start")) {
                Reply.Json(200, """{"commitment":"${encode(sha256("OpenRho key door commitment v1".toByteArray(), decode(key), decode(nonce)))}"}""")
            } else {
                val hello = Json.parseToJsonElement(request.bodyText).jsonObject
                fun part(name: String) = decode(hello.getValue(name).jsonPrimitive.content)
                fun number(label: String, length: Int): String {
                    val hash = sha256(label.toByteArray(), decode(key), decode(nonce), part("phoneKey"), part("phoneNonce"))
                    return BigInteger(1, hash.copyOf(8)).mod(BigInteger.TEN.pow(length)).toString().padStart(length, '0')
                }
                sixDigits = number("OpenRho key door digits v1", 6)
                fourDigits = number("OpenRho key door answer v1", 4)
                Reply.Json(200, """{"computerKey":"$key","computerNonce":"$nonce"}""")
            }
        }
        return try {
            val server = OpenCodeServer(url = "${fixture.url}/v1/machines/m1/c", username = "", password = "", name = "Studio")
            KeyDoorClient.liveValue.meet(server, "Phone").also(meeting::complete)
        } finally {
            fixture.close()
        }
    }

    private fun sha256(vararg parts: ByteArray) = MessageDigest.getInstance("SHA-256").run { parts.forEach(::update); digest() }
    private fun decode(text: String) = Base64.getUrlDecoder().decode(text)
    private fun encode(bytes: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
}
