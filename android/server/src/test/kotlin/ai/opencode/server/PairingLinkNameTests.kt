package ai.opencode.server

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test

/** A pairing QR payload or deep link's optional `name` names the server it pairs. */
class PairingLinkNameTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test
    fun theQRPayloadAndDeepLinkCarryAName() {
        val qr = OpenCodePairingLink.decode("""{"code":"abc","urls":["https://box.example"],"name":" Anomaly Box "}""")!!
        assertEquals("Anomaly Box", qr.name)
        val deepLink = OpenCodePairingLink.decode("opencode-ios://pair?code=abc&url=https://box.example&name=Anomaly%20Box")
        assertEquals(qr, deepLink)
        assertEquals("Anomaly Box", qr.normalizedForRedemption.server.name)
        // Sharing keeps it.
        assertEquals(qr, OpenCodePairingLink.decode(qr.deepLinkURL))
    }

    @Test
    fun withoutANameNothingChanges() {
        for (text in listOf(
            """{"code":"abc","urls":["https://box.example"]}""",
            """{"code":"abc","urls":["https://box.example"],"name":"  "}""",
            "opencode-ios://pair?code=abc&url=https://box.example",
            "opencode-ios://pair?code=abc&url=https://box.example&name=",
        )) {
            val link = OpenCodePairingLink.decode(text)
            assertEquals(text, OpenCodePairingLink(origin = "https://box.example", code = "abc"), link)
            assertEquals(text, OpenCodePairingLink.decode("opencode-ios://pair?code=abc&url=https://box.example")!!.deepLinkURL, link!!.deepLinkURL)
        }
    }

    @Test
    fun otherAndRepeatedParametersAreStillRejected() {
        for (text in listOf(
            "opencode-ios://pair?code=abc&url=https://box.example&name=A&name=B",
            "opencode-ios://pair?code=abc&url=https://box.example&name=A&label=B",
        )) {
            assertNull(text, OpenCodePairingLink.decode(text))
        }
    }

    @Test
    fun theLinksNameWinsOverTheComputersButNotTheUsers() = runTest {
        val fixture = WireFixture { request ->
            when (request.route) {
                "GET /auth/connect/abc" -> Reply.Json(200, """{"token":"1790000000.synthetic_token_signature","device":{"name":"exe-vm"}}""")
                else -> Reply.status(404)
            }
        }
        try {
            val link = OpenCodePairingLink.decode("opencode-ios://pair?code=abc&url=${fixture.server.url}&name=Anomaly%20Box")!!
            val paired = OpenCodeClient.liveValue.redeemPairing(link)
            assertEquals("Anomaly Box", paired.name)
            assertEquals("Anomaly Box", paired.keepingLocalSettings(emptyList()).name)
            val renamed = OpenCodeServer(url = paired.url, username = "opencode", password = "1780000000.old", name = "Desk")
            assertEquals("Desk", paired.keepingLocalSettings(listOf(renamed)).name)
        } finally {
            fixture.close()
        }
    }

    @Test
    fun aComputerIsCalledWhatItCallsItselfNotWhatItsTunnelIsCalled() = runTest {
        val fixture = WireFixture { request ->
            when (request.route) {
                "GET /auth/connect/abc" -> Reply.Json(200, """{"token":"1790000000.synthetic_token_signature"}""")
                "GET /api/info" -> Reply.Json(200, """{"version":"2","pid":1,"hostname":"MyBabyGirl.local","urls":[]}""")
                else -> Reply.status(404)
            }
        }
        try {
            val paired = OpenCodeClient.liveValue.redeemPairing(OpenCodePairingLink(origin = fixture.server.url, code = "abc"))
            assertEquals("MyBabyGirl", paired.displayName)
            assertEquals("MyBabyGirl", paired.friendlyName(among = emptyList()))
            assertEquals("Desk", paired.copy(name = "Desk").friendlyName(among = emptyList()))
            // An older entry's name for itself stays when a later pairing has none.
            assertEquals("MyBabyGirl", paired.copy(reportedHostname = null).keepingLocalSettings(listOf(paired)).displayName)
        } finally {
            fixture.close()
        }
        assertEquals("Your Computer", friendlyServerName("https://violet-otter-lamp.opentunnel.xyz"))
        assertEquals("Your Computer", friendlyServerName("https://decreased-metal.trycloudflare.com"))
        for (nothing in listOf(null, "", "localhost", "10.0.0.5", "localhost.localdomain")) assertNull(computerName(nothing))
    }
}
