package ai.opencode.app

import ai.opencode.core.haptics.HapticsClient
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.awaitCancellation
import java.time.Instant
import ai.opencode.core.dependencies.UuidClient
import ai.opencode.core.dependencies.ImmediateClock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.Clock
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.PairingPictureClient
import kotlinx.coroutines.CoroutineScope
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test

/** A computer that draws a picture: nothing is redeemed until the person says it is the same one. */
class PairingPictureAppTests {
    @get:Rule val isolation = TestIsolationRule()

    private val shared = AppTestShared()
    private lateinit var effects: CoroutineScope

    private val code = """{"code":"abc","urls":["http://10.0.10.26:4196"],"picture":"frog"}"""

    @Test fun theCodeIsRedeemedOnlyOnYes() = runTest {
        effects = detachedScope(coroutineContext)
        var redeemed = 0
        var seen = 0
        // Asked from the Add Server sheet, as a pasted link is.
        val store = shared.appStore(shared.appState().copy(isEditingServer = true), effects) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                redeemPairing = {
                    redeemed += 1
                    OpenCodeServer(url = "http://10.0.10.26:4196", username = "opencode", password = "1790000000.sig")
                },
                health = { awaitCancellation() },
            )
            this[PairingPictureClient] = PairingPictureClient(seen = { seen += 1 })
            this[HapticsClient] = HapticsClient()
            this[Clock] = ImmediateClock()
            this[DateClient] = DateClient.constant(Instant.ofEpochSecond(100))
            this[UuidClient] = UuidClient.incrementing()
        }
        store.exhaustive = false

        store.send(AppFeature.Action.PairingCodeScanned(code))
        assertEquals(2, store.state.pairingPicture?.picture)
        assertNull(store.state.connectionAttempt)
        assertEquals(false, store.state.isEditingServer)
        store.send(AppFeature.Action.PairingPictureRejected)
        assertNull(store.state.pairingPicture)
        assertEquals(0, redeemed)

        store.send(AppFeature.Action.PairingCodeScanned(code))
        store.send(AppFeature.Action.PairingPictureConfirmed)
        assertEquals(true, store.state.pairingPicture?.confirmed)
        assertEquals(AppFeature.State.Connection.Pairing, store.state.connection)
        store.receiveCase<AppFeature.Action.PairingRedeemed>()
        assertEquals(1, redeemed)
        store.skipInFlightEffects()
    }
}
