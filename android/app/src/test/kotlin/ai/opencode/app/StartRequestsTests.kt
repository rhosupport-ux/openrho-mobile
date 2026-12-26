package ai.opencode.app

import ai.opencode.core.sharing.shared
import ai.opencode.feature.drawer.HomeFeature
import ai.opencode.feature.session.SessionFeature
import ai.opencode.feature.settings.onboarding.ResonanceFeature
import ai.opencode.feature.settings.start.StartFeature
import ai.opencode.feature.settings.start.StartFeature.Page
import ai.opencode.feature.settings.start.StartFeature.Tab
import ai.opencode.local.thisPhoneServer
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.model.OpenCodeHomeSnapshot
import ai.opencode.server.model.OpenCodeSession
import ai.opencode.server.model.StartAnswers
import java.time.Instant
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The first start leads the app until there is a computer; nobody lands in pairing. */
class StartRequestsTests {
    private val shared = AppTestShared()
    private val computer = OpenCodeServer(url = "http://10.0.0.9:4096", username = "opencode", password = "c")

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
        shared.run { shared(ServerSharedKeys.savedServers).set(listOf(computer)) }
        val state = shared.appState()
        assertFalse(state.copy(start = state.start.copy(page = Page.Choose)).showsStart)
    }

    @Test
    fun aModelReadyOnThePhoneIsNoComputerUntilThePersonChatsWithIt() {
        shared.run { shared(ServerSharedKeys.savedServers).set(listOf(thisPhoneServer())) }
        val state = shared.appState().let { it.copy(start = it.start.copy(page = Page.Choose, isLookingAround = true)) }
        assertTrue("the page of models stays open over the tabs", state.looksAround)
        val opening = state.copy(connection = AppFeature.State.Connection.LoadingHome(thisPhoneServer()))
        assertFalse("nothing is paired on the way in", opening.showsResonance)
        shared.run { shared(ServerSharedKeys.savedServer).set(thisPhoneServer()) }
        assertFalse(shared.appState().showsResonance)
    }

    @Test
    fun openingThePhonesOwnChatsPlaysNoPairing() = runTest {
        shared.run { shared(ServerSharedKeys.savedServers).set(listOf(thisPhoneServer())) }
        val state = shared.appState().let { it.copy(resonance = it.resonance.copy(isFirstRun = true, isShowing = true)) }
        val effects = detachedScope(coroutineContext)
        val store = shared.appStore(state, effects)
        store.exhaustive = false
        store.send(AppFeature.Action.ServerTapped(thisPhoneServer()))
        assertEquals(ResonanceFeature.Landing.None, store.state.resonance.landing)
        assertFalse(store.state.showsResonance)
        effects.skipInFlightEffects()
    }

    @Test
    fun withoutAComputerThereIsNobodyToTell() {
        shared.run { shared(ServerSharedKeys.startAnswers).set(StartAnswers(job = "maker")) }
        assertNull(shared.appState().startNews)
    }

    @Test
    fun youLeadsToSettingsOnceAComputerIsThere() = runTest {
        val asked = AppFeature.Action.Start(StartFeature.Action.Asked(StartFeature.Request.Settings))
        val without = shared.appStore(shared.appState(), detachedScope(coroutineContext))
        without.exhaustive = false
        without.send(asked)
        assertNull(without.state.home)

        val home = shared.run {
            HomeFeature.State(server = computer, snapshot = OpenCodeHomeSnapshot(projects = emptyList(), sessions = emptyList(), activeSessionIDs = emptySet()))
        }
        val state = shared.appState().let { it.copy(home = home, start = it.start.copy(tab = Tab.Everything)) }
        val store = shared.appStore(state, detachedScope(coroutineContext))
        store.exhaustive = false
        store.send(asked)
        store.receive({ it is AppFeature.Action.Home && it.action == HomeFeature.Action.SettingsTapped }, "home.settingsTapped")
        assertEquals(true, store.state.home?.isSettingsShown)
    }

    @Test
    fun whateverOpensAnotherSessionBringsTheChatToTheFront() = runTest {
        val session = OpenCodeSession(id = "ses_1", serverTitle = "Orders", projectID = "p", directory = "/project", updatedAt = Instant.ofEpochSecond(1))
        val home = shared.run {
            HomeFeature.State(server = computer, snapshot = OpenCodeHomeSnapshot(projects = emptyList(), sessions = listOf(session), activeSessionIDs = emptySet()))
                .copy(sessionDetail = SessionFeature.State.session(computer, session))
        }
        val state = shared.appState().let { it.copy(home = home, start = it.start.copy(tab = Tab.Everything)) }
        val effects = detachedScope(coroutineContext)
        val store = shared.appStore(state, effects)
        store.exhaustive = false
        store.send(AppFeature.Action.Start(StartFeature.Action.TabPicked(Tab.Code)))
        assertEquals("a tab alone stays", Tab.Code, store.state.start.tab)
        assertEquals(false, store.state.start.inThread)
        store.send(AppFeature.Action.Home(HomeFeature.Action.NewSessionTapped))
        assertNull(store.state.home?.sessionDetail?.session)
        assertEquals(true, store.state.start.inThread)
        effects.skipInFlightEffects()
    }
}
