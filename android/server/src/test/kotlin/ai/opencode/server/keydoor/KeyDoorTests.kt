package ai.opencode.server.keydoor

import ai.opencode.server.keydoor.KeyDoor.Commitment
import ai.opencode.server.keydoor.KeyDoor.Lock
import ai.opencode.server.keydoor.KeyDoor.Provider
import ai.opencode.server.keydoor.KeyDoor.Request
import ai.opencode.server.keydoor.KeyDoor.Reveal
import ai.opencode.server.keydoor.KeyDoor.Typed
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** `key-door.json` holds values the computer's own code made, with synthetic keys: both halves must agree on each. */
class KeyDoorTests {
    private val values = Json.parseToJsonElement(requireNotNull(javaClass.getResource("/key-door.json")).readText()).jsonObject
    private fun JsonObject.text(name: String) = getValue(name).jsonPrimitive.content
    private val computer = values.getValue("computer").jsonObject
    private val phone = values.getValue("phone").jsonObject
    private val keys = KeyDoorKeys(phone.text("privateKey"))
    private val computerNonce = KeyDoor.random32()

    /** The computer, or a cloud that plays one, with the real maths. */
    private fun reveal(key: String = computer.text("publicKey"), nonce: String = computerNonce) = Reveal(key, nonce)
    private fun bound(reveal: Reveal) = Commitment(KeyDoor.commit(reveal.computerKey, reveal.computerNonce))
    @Test
    fun theMathsIsTheComputers() {
        for (name in listOf("computer", "phone", "once")) {
            val pair = values.getValue(name).jsonObject
            assertEquals(name, pair.text("publicKey"), KeyDoorKeys(pair.text("privateKey")).publicKey)
        }
        assertEquals(values.text("commitment"), KeyDoor.commit(computer.text("publicKey"), values.text("computerNonce")))
        val hello = KeyDoor.Hello(phone.text("publicKey"), values.text("phoneNonce"), "")
        val shown = Reveal(computer.text("publicKey"), values.text("computerNonce"))
        assertEquals(values.text("digits"), KeyDoor.digits(shown, hello))
        assertEquals(values.text("answer"), KeyDoor.answer(shown, hello))
        for (ask in values.getValue("asked").jsonArray.map { it.jsonObject }) {
            assertEquals(ask.text("text"), KeyDoor.asked(ask.text("method"), ask.text("address"), ask.text("body").toByteArray()))
        }
    }

    @Test
    fun aSealedRequestIsTheOneTheComputerOpens() {
        val lock = Lock(computer.text("publicKey"), values.text("door"), values.getValue("at").jsonPrimitive.long)
        val ask = values.getValue("asked").jsonArray[0].jsonObject
        for (box in values.getValue("boxes").jsonArray.map { it.jsonObject }) {
            val request = when (box.text("action")) {
                "add" -> Request.Add(Provider.OpenAI, box.text("text"))
                "pick" -> Request.Pick(Provider.Google, box.text("text"))
                else -> Request.Ask(ask.text("method"), ask.text("address"), ByteArray(0))
            }
            val sealed = requireNotNull(KeyDoor.seal(keys, lock, request, values.getValue("once").jsonObject.text("privateKey")))
            assertEquals(box.text("action"), box.text("data"), sealed.data)
            assertEquals(box.text("enc"), sealed.enc)
            assertEquals(phone.text("publicKey"), sealed.phoneKey)
        }
        // Each real one is sealed with a new one-time key.
        val known = keys.copy(computers = listOf(lock.computerKey))
        val add = Request.Add(Provider.OpenAI, "sk-test-SYNTHETIC")
        assertNotEquals(KeyDoor.seal(known, lock, add)!!.enc, KeyDoor.seal(known, lock, add)!!.enc)
    }

    @Test
    fun nothingIsSealedToAComputerThisPhoneWasNotLetInTo() {
        val lock = Lock(computer.text("publicKey"), values.text("door"), 1)
        assertNull(KeyDoor.seal(keys, lock, Request.Add(Provider.OpenAI, "sk-test-SYNTHETIC")))
        // The key a cloud puts in the lock's place, though the phone knows another computer.
        val cloud = KeyDoorKeys.fresh().publicKey
        val known = keys.copy(computers = listOf(lock.computerKey))
        assertNull(KeyDoor.seal(known, lock.copy(computerKey = cloud), Request.Add(Provider.OpenAI, "sk-test-SYNTHETIC")))
        // A key of small order gives no secret.
        val nothing = KeyDoor.encode(ByteArray(32))
        assertNull(KeyDoor.seal(keys.copy(computers = listOf(nothing)), lock.copy(computerKey = nothing), Request.Pick(Provider.Google, "x")))
    }

    @Test
    fun theComputersKeyIsKeptOnlyAfterItsFourDigits() {
        val opening = KeyDoor.Opening(keys, "Phone", null)
        assertEquals("before anything was shown", Typed.Over, opening.typed("0000"))
        val reveal = reveal()
        val digits = requireNotNull(opening.digits(bound(reveal), reveal))
        assertTrue(digits, Regex("\\d{6}").matches(digits))
        assertNull("a phone that didn't scan takes no proof", opening.provenBy(reveal.copy(proof = KeyDoor.random32())))
        val answer = KeyDoor.answer(reveal, opening.hello)
        val kept = opening.typed(answer) as Typed.Kept
        assertEquals(listOf(reveal.computerKey), kept.keys.computers)
        assertEquals("once", Typed.Over, opening.typed(answer))
    }

    @Test
    fun threeWrongTriesThrowTheMeetingAway() {
        val opening = KeyDoor.Opening(keys, "Phone", null)
        val reveal = reveal()
        opening.digits(bound(reveal), reveal)
        val answer = KeyDoor.answer(reveal, opening.hello)
        val wrong = if (answer == "0000") "0001" else "0000"
        assertEquals(Typed.Wrong(2), opening.typed(wrong))
        assertEquals(Typed.Wrong(1), opening.typed(wrong))
        assertEquals(Typed.Over, opening.typed(wrong))
        assertEquals("the right ones come too late", Typed.Over, opening.typed(answer))
    }

    @Test
    fun aComputerThatChangesItsValuesShowsNoDigits() {
        val opening = KeyDoor.Opening(keys, "Phone", null)
        val promised = bound(reveal())
        assertNull(opening.digits(promised, reveal(nonce = KeyDoor.random32())))
        assertNull(opening.digits(promised, reveal(key = KeyDoorKeys.fresh().publicKey)))
        assertNull(opening.digits(promised, Reveal("short", "short")))
        assertEquals(Typed.Over, opening.typed("0000"))
    }

    @Test
    fun aScannedCodeKeepsTheKeyFromTheScreenAndOnlyWithTheComputersProof() {
        val scan = values.getValue("scan").jsonObject
        val code = requireNotNull(KeyDoor.scanned(scan.text("link")))
        assertEquals(computer.text("publicKey"), code.computerKey)
        val opening = KeyDoor.Opening(keys, "Phone", code)
        assertNotNull(opening.hello.proof)
        // The cloud answers itself: nothing, a guess, the phone's own proof back.
        for (proof in listOf(null, KeyDoor.random32(), opening.hello.proof)) {
            assertNull(opening.provenBy(reveal().copy(proof = proof)))
        }
        // The computer's real answer, made with the same values by its own code.
        val real = KeyDoor.scanAnswer(code, opening.hello)
        val kept = requireNotNull(opening.provenBy(Reveal(KeyDoorKeys.fresh().publicKey, computerNonce, real)))
        assertEquals("the key read off the screen, not the one that came over the wire", listOf(code.computerKey), kept.computers)

        val hello = KeyDoor.Hello(phone.text("publicKey"), values.text("phoneNonce"), scan.text("name"))
        assertEquals(scan.text("proof"), KeyDoor.scanProof(code, hello))
        assertEquals(scan.text("answer"), KeyDoor.scanAnswer(code, hello))
    }

    @Test
    fun onlyTheDoorsOwnLinkIsACode() {
        val link = values.getValue("scan").jsonObject.text("link")
        for (other in listOf("", "$link ", link.replace("door", "pair"), link.dropLast(1), link.replace("openrho", "https"))) {
            assertNull(other, KeyDoor.scanned(other))
        }
    }

    @Test
    fun theKeysNeverPrint() {
        assertFalse(keys.copy(computers = listOf("c")).toString().contains(keys.privateKey))
    }

    /** The same words as the computer's `pushID` (rho key-door tests). */
    @Test
    fun eachComputerHasItsOwnPushID() {
        val a = "A".repeat(43)
        val b = "B".repeat(43)
        assertEquals("d3d961d1-66a6-e962-a998-75a790e57a58", KeyDoor.pushID(phoneKey = a, computerKey = b))
        assertNotEquals(KeyDoor.pushID(a, a), KeyDoor.pushID(a, b))
    }
}
