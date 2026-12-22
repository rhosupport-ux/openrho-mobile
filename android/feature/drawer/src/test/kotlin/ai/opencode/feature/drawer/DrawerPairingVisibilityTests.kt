// OpenRho origin: new test file for OpenRho's pairing visibility (spec §9):
// a private computer's sessions are listed or targeted only once its machine
// is paired, and only while their last read from it lasts.
package ai.opencode.feature.drawer

import ai.opencode.feature.drawer.list.drawerOtherServers
import ai.opencode.server.CachedHomeSnapshot
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.OpenCodeHomeSnapshot
import ai.opencode.server.model.OpenCodeSession
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class DrawerPairingVisibilityTests {
    private fun server(url: String) = OpenCodeServer(url = url, username = "", password = "")

    private fun session(id: String) = OpenCodeSession(
        id = id, serverTitle = id, projectID = "p", directory = "/project",
        updatedAt = Instant.ofEpochSecond(1), idleMilliseconds = null, viewedMilliseconds = null,
    )

    private fun snapshot(server: OpenCodeServer, vararg ids: String) =
        server.persistenceID to CachedHomeSnapshot(
            serverID = server.persistenceID,
            snapshot = OpenCodeHomeSnapshot(projects = emptyList(), sessions = ids.map { session(it) }, activeSessionIDs = emptySet()),
        )

    @Test fun anUnpairedComputersCachedSessionsAreNeverListed() {
        val paired = server("http://localhost:10")
        val stranger = server("http://localhost:11")
        val cached = mapOf(snapshot(paired, "p1"), snapshot(stranger, "s1", "s2"))

        val listed = drawerOtherServers(listOf(paired), emptySet(), cached, currentServerID = "current")
        assertEquals(listOf(paired), listed.map { it.server })
        assertEquals(listOf("p1"), listed.single().snapshot.sessions.map { it.id })

        // Pairing the computer is what lets its sessions in; nothing else changes.
        val afterPairing = drawerOtherServers(listOf(paired, stranger), emptySet(), cached, currentServerID = "current")
        assertEquals(listOf(paired, stranger), afterPairing.map { it.server })
        assertEquals(listOf("s1", "s2"), afterPairing.last().snapshot.sessions.map { it.id })
    }

    @Test fun theCurrentHiddenAndUnreadComputersAreSkipped() {
        val current = server("http://localhost:9")
        val shown = server("http://localhost:10")
        val hidden = server("http://localhost:11")
        val unread = server("http://localhost:12")
        val cached = mapOf(snapshot(current, "c1"), snapshot(shown, "s1"), snapshot(hidden, "h1"))

        val listed = drawerOtherServers(
            listOf(current, shown, hidden, unread),
            hiddenServerIDs = setOf(hidden.persistenceID),
            cached,
            currentServerID = current.persistenceID,
        )
        assertEquals(listOf(shown), listed.map { it.server })
        assertEquals(listOf("s1"), listed.single().snapshot.sessions.map { it.id })
    }
}
