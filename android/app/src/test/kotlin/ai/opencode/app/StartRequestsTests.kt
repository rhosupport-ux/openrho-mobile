package ai.opencode.app

import ai.opencode.core.sharing.shared
import ai.opencode.feature.settings.start.StartFeature.Page
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.model.StartAnswers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The first start leads the app until there is a computer; nobody lands in pairing. */
class StartRequestsTests {
    private val shared = AppTestShared()

    @Test
    fun aNewPhoneOpensOnTheOpeningAndEveryPageOfTheStartCoversIt() {
        val state = shared.appState()
        assertTrue(state.showsResonance)
        assertFalse("the opening itself", state.showsStart)
        assertTrue(state.copy(start = state.start.copy(page = Page.Choose)).showsStart)
        val looking = state.copy(start = state.start.copy(page = Page.Choose, isLookingAround = true))
        assertFalse(looking.showsStart)
        assertTrue(looking.looksAround)
    }

    @Test
    fun aSavedComputerNeverSeesTheFirstStart() {
        val computer = OpenCodeServer(url = "http://10.0.0.9:4096", username = "opencode", password = "c")
        shared.run { shared(ServerSharedKeys.savedServers).set(listOf(computer)) }
        val state = shared.appState()
        assertFalse(state.copy(start = state.start.copy(page = Page.Choose)).showsStart)
    }

    @Test
    fun withoutAComputerThereIsNobodyToTell() {
        shared.run { shared(ServerSharedKeys.startAnswers).set(StartAnswers(job = "maker")) }
        assertNull(shared.appState().startNews)
    }
}
