package ai.opencode.feature.settings.start

import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.settings.HapticsRecorder
import ai.opencode.feature.settings.start.StartFeature.Action
import ai.opencode.feature.settings.start.StartFeature.Page
import ai.opencode.feature.settings.start.StartFeature.Request
import ai.opencode.feature.settings.start.StartFeature.State
import ai.opencode.feature.settings.start.StartFeature.Tab
import java.io.File
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class StartFeatureTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun TestScope.start(state: State = State()) = TestStore(state, StartFeature(), this) { this[HapticsClient] = HapticsRecorder().client }

    private val catalog = StartCatalog.read(File("../../../shared/first-start/start.json").inputStream())

    @Test
    fun theFirstStartHasAWayOnAndAWayBack() = runTest {
        val store = start()
        store.send(Action.Go(Page.Show)) { it.copy(page = Page.Show) }
        store.send(Action.Next) { it.copy(page = Page.Choose) }
        store.send(Action.Chosen(Page.Connect)) { it.copy(page = Page.May, after = Page.Connect) }
        store.send(Action.Back) { it.copy(page = Page.Choose) }
        store.send(Action.Chosen(Page.SignIn)) { it.copy(page = Page.May, after = Page.SignIn) }
        store.send(Action.Next) { it.copy(page = Page.SignIn) }
        store.finish()
    }

    @Test
    fun onlyLookingStillAsksWhatThePhoneMayDoFirst() = runTest {
        val store = start(State(page = Page.Choose))
        store.send(Action.Chosen(null)) { it.copy(page = Page.May) }
        store.send(Action.Next) { it.copy(isLookingAround = true, tab = Tab.Everything, before = Tab.Chat) }
        store.finish()
    }

    @Test
    fun theOneAnswerIsKeptAndNobodyHasHeardItYet() = runTest {
        val store = start()
        store.send(Action.JobPicked("teacher"))
        store.send(Action.HandTapped("Gmail"))
        store.send(Action.HandTapped("Imagine"))
        store.send(Action.HandTapped("Gmail"))
        assertEquals("teacher", store.state.job)
        assertEquals("educator", store.state.answers.value.role)
        assertEquals(listOf("Imagine"), store.state.hands)
        assertFalse("the first start only fills what the computer doesn't know", store.state.answers.value.replaces)
        store.send(Action.AboutTapped(true)) { it.copy(isAboutOpen = true) }
        store.send(Action.JobPicked("maker"))
        assertTrue("changed on purpose", store.state.answers.value.replaces)
        store.finish()
    }

    @Test
    fun lookingAroundIsRememberedAndConnectingLeadsBackToIt() = runTest {
        val store = start(State(page = Page.Choose))
        store.send(Action.LookAroundTapped) { it.copy(isLookingAround = true, tab = Tab.Everything, before = Tab.Chat) }
        assertTrue(State().isLookingAround)
        store.send(Action.Go(Page.Connect)) { it.copy(page = Page.Connect, isLookingAround = false) }
        store.send(Action.Back) { it.copy(isLookingAround = true) }
        store.finish()
    }

    @Test
    fun askingForSomethingOpensTheChat() = runTest {
        val store = start(State(tab = Tab.Everything, openCard = "gmail"))
        store.send(Action.Asked(Request.Ask("Help me set up Gmail in OpenRho."))) { it.copy(tab = Tab.Chat, inThread = true, openCard = null) }
        store.finish()
    }

    @Test
    fun aPlaceStartsFromItsBeginningAndTheFolderGoesBackToWhereItWas() = runTest {
        val store = start(State(inThread = true))
        store.send(Action.TabPicked(Tab.Code)) { it.copy(tab = Tab.Code, inThread = false, before = Tab.Home) }
        store.send(Action.TabPicked(Tab.Everything)) { it.copy(tab = Tab.Everything, before = Tab.Code) }
        store.send(Action.TabPicked(Tab.Everything)) { it.copy(tab = Tab.Code, before = Tab.Code) }
        store.finish()
    }

    @Test
    fun backFromAChatLandsInItsOwnList() = runTest {
        val store = start(State(tab = Tab.Home))
        store.send(Action.ThreadOpened) { it.copy(inThread = true) }
        store.send(Action.ThreadClosed(code = true)) { it.copy(inThread = false, tab = Tab.Code) }
        store.send(Action.ThreadOpened) { it.copy(inThread = true) }
        store.send(Action.ThreadClosed(code = false)) { it.copy(inThread = false, tab = Tab.Chat) }
        store.finish()
    }

    @Test
    fun theSamplesFitTheJobUntilAnotherIsAskedFor() = runTest {
        val store = start()
        for (job in catalog.jobs) for (tool in listOf("imagine", "search", "voice")) {
            store.send(Action.JobPicked(job.id)) { it.copy(samples = emptyMap()) }
            assertTrue(store.state.sampleIndex(tool, catalog) in catalog.samples(tool).indices)
        }
        store.send(Action.SamplePicked("voice", 1)) { it.copy(samples = mapOf("voice" to 1)) }
        assertEquals(1, store.state.sampleIndex("voice", catalog))
        store.finish()
    }

    @Test
    fun everyPictureAndVoiceTheCatalogNamesIsThere() {
        val named = catalog.icons.values + catalog.jobs.map { it.icon } +
            catalog.cards.flatMap { listOfNotNull(it.photo, it.icon, it.badge) } + catalog.samples.values.flatten().flatMap { it.files }
        assertEquals(emptyList<String>(), named.filterNot { File("../../../shared/first-start/$it").exists() })
    }

    @Test
    fun nothingInTheCatalogNamesAPriceOrAShop() {
        val words = catalog.cards.joinToString("\n") { "${it.name} ${it.line} ${it.note}" }
        assertFalse(Regex("[$€£]\\s?\\d|per month|/mo\\b|coming soon|\\bbuy\\b", RegexOption.IGNORE_CASE).containsMatchIn(words))
    }
}
