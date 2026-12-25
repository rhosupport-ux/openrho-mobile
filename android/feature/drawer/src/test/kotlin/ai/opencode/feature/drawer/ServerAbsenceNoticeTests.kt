package ai.opencode.feature.drawer

import ai.opencode.feature.drawer.HomeConnectionFeature.State.ConnectionStatus
import ai.opencode.feature.session.ServerConnectionNotice
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.rhobear.ServerAbsence
import android.app.Application
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.time.Instant

/** What the pill says of a computer that's away ("2 hours ago" is Android's own wording, so Robolectric). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class ServerAbsenceNoticeTests {
    private val studio = OpenCodeServer(url = "https://studio.example", username = "", password = "", name = "Studio")

    @Test
    fun thePillSaysWhyTheComputerIsAwayAndWhenItWasSeen() {
        val now = Instant.ofEpochSecond(1_000_000)
        fun away(reason: ServerAbsence.Reason, seen: Long? = 7_200, rejected: Boolean = false) = ServerConnectionNotice(
            status = ConnectionStatus.disconnected, credentialsRejected = rejected, errorMessage = null, server = studio, isSwitching = false,
            absence = ServerAbsence(reason, seen?.let { now.minusSeconds(it) }), now = now,
        )
        assertEquals("OpenRho is closed on Studio", away(ServerAbsence.Reason.Closed)?.title)
        assertEquals("Last seen 2 hours ago", away(ServerAbsence.Reason.Closed)?.detail)
        assertEquals("Last seen just now", away(ServerAbsence.Reason.Closed, seen = -3)?.detail)
        assertEquals("Phone access is off on Studio", away(ServerAbsence.Reason.SwitchedOff)?.title)
        assertEquals("Studio is off or has no internet", away(ServerAbsence.Reason.Lost)?.title)
        assertEquals("Studio isn’t connected", away(ServerAbsence.Reason.NotConnected, seen = null)?.title)
        assertEquals("OpenRho may be closed there", away(ServerAbsence.Reason.NotConnected, seen = null)?.detail)
        assertEquals("You have no internet", away(ServerAbsence.Reason.NoInternet)?.title)
        assertEquals("Your chats are still here to read", away(ServerAbsence.Reason.NoInternet)?.detail)
        assertEquals("Try Again", away(ServerAbsence.Reason.Closed)?.action)
        assertEquals(ServerConnectionNotice.Action.retry, away(ServerAbsence.Reason.Closed)?.primary)
        assertEquals("a refused sign-in comes first", ServerConnectionNotice.Kind.signInFailed, away(ServerAbsence.Reason.Closed, rejected = true)?.kind)
    }
}
