package ai.opencode.server

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PairingPictureTests {
    /** The vectors desktop, iPhone and Android share. */
    @Test fun anAccountComputerAndThePhoneGetTheSameNumber() {
        assertEquals(3, accountPicture("machine-1", "phone-1"))
        assertEquals(0, accountPicture("mch_8f3a", "iphone-91c2"))
    }

    @Test fun theQrNamesThePictureAndALinkNeverCarriesIt() {
        val link = OpenCodePairingLink.decode("""{"code":"abc","urls":["http://192.168.1.10:4096"],"picture":"frog"}""")!!
        assertEquals("frog", link.picture)
        assertEquals("frog", link.normalizedForRedemption.picture)
        assertNull(OpenCodePairingLink.decode(link.deepLinkURL)!!.picture)
        assertNull(OpenCodePairingLink.decode("""{"code":"abc","urls":["http://192.168.1.10:4096"]}""")!!.picture)
    }
}
