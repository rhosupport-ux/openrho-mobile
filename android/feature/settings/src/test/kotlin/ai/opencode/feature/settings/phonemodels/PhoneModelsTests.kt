package ai.opencode.feature.settings.phonemodels

import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.settings.phonemodels.PhoneModelsFeature.Action
import ai.opencode.feature.settings.phonemodels.PhoneModelsFeature.State
import ai.opencode.phone.PhoneModelCard
import ai.opencode.phone.PhoneModelFailure
import ai.opencode.phone.PhoneModelHit
import ai.opencode.phone.PhoneModelState
import ai.opencode.phone.PhoneModelVerdict
import ai.opencode.phone.voices
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Settings › Models on this phone: the read, the downloads, the two questions, the search, and the key. */
class PhoneModelsTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun offer(
        name: String = "Qwen3.5 4B",
        sha: String = "a",
        bytes: Long = 2_700_000_000,
        verdict: PhoneModelVerdict = PhoneModelVerdict.Well,
        isFound: Boolean = false,
    ) = PhoneModelOffer(
        PhoneModelCard(
            name = name, maker = "Alibaba", country = "China", licence = "Apache-2.0", repo = "unsloth/$sha-GGUF",
            commit = "commit-$sha", file = "$sha.gguf", bytes = bytes, sha256 = sha, usesTools = true,
        ),
        verdict, "Writes and checks code.", isFound,
    )

    private val qwen = offer()
    private val hit = PhoneModelHit("acme/Tiny-GGUF", downloads = 7, isGated = false)
    private val file = PhoneModelFile("tiny-Q4_K_M.gguf", 1_000_000, "abc123", PhoneModelVerdict.Well)
    private val details = PhoneModelDetails(hit.repo, "0123456789abcdef0123456789abcdef01234567", false, listOf(file))

    /** What the page's client answers, with every call kept. */
    private class Fake {
        val calls = CopyOnWriteArrayList<String>()
        val states = MutableStateFlow(PhoneModelStates())
        var catalog = emptyList<PhoneModelOffer>()
        var canRun = true
        var inUse: String? = null
        var search: PhoneAnswer<List<PhoneModelHit>, PhoneSearchFailure> = PhoneAnswer.Success(emptyList())
        var details: PhoneAnswer<PhoneModelDetails, PhoneModelFailure> = PhoneAnswer.Failure(PhoneModelFailure.Gone)
        var added: PhoneAnswer<PhoneModelOffer, PhoneModelFailure> = PhoneAnswer.Failure(PhoneModelFailure.Gone)
        var keyCheck: PhoneKeyCheck = PhoneKeyCheck.Works

        val client = PhoneModelsClient(
            canRun = { canRun },
            catalog = { catalog },
            states = { states },
            load = { card, mobile -> calls += "load ${card.id} $mobile" },
            pause = { calls += "pause $it" },
            resume = { calls += "resume $it" },
            delete = { calls += "delete $it" },
            usedBytes = { 5 },
            freeBytes = { 41_000_000_000 },
            search = { calls += "search $it"; search },
            details = { calls += "details ${it.repo}"; details },
            addFound = { hit, file, commit -> calls += "add ${hit.repo} ${file.name} $commit"; added },
            link = { PhoneLink.WiFi },
            keyCheck = { calls += "key"; keyCheck },
            inUse = { inUse },
            use = { calls += "use $it" },
        )
    }

    private val fake = Fake()

    private fun TestScope.store(state: State = State()) = TestStore(state, PhoneModelsFeature(), this) { this[PhoneModelsClient] = fake.client }

    private suspend fun TestStore<State, Action>.after(action: Action, update: ((State) -> State)? = null) {
        send(action, update)
        finish()
    }

    // MARK: Opening the page

    @Test fun openingThePageReadsEverythingAndFollowsTheStates() = runTest {
        fake.catalog = listOf(qwen)
        fake.inUse = qwen.id
        fake.states.value = PhoneModelStates(mapOf(qwen.id to PhoneModelState.Ready))
        val store = store()
        store.send(Action.Task) { it.copy(isOpen = true, isReading = true) }
        store.receive(Action.Read(listOf(qwen), 5, 41_000_000_000, PhoneLink.WiFi, qwen.id)) {
            it.copy(isReading = false, catalog = listOf(qwen), usedBytes = 5, freeBytes = 41_000_000_000, inUse = qwen.id)
        }
        store.receive(Action.StatesRead(fake.states.value)) {
            it.copy(states = mapOf(qwen.id to PhoneModelState.Ready), usedBytes = qwen.card.bytes)
        }
        assertEquals(listOf(qwen), store.state.onPhone)
        assertNull("Opening the page on a ready model stays quiet", store.state.note)
        store.after(Action.Disappeared) { it.copy(isOpen = false) }
    }

    @Test fun statesThatChangeWhileThePageIsClosedAreCaughtUpOnReopen() = runTest {
        fake.catalog = listOf(qwen)
        val half = PhoneModelStates(mapOf(qwen.id to PhoneModelState.Loading(1_200_000_000, qwen.card.bytes)))
        fake.states.value = half
        val store = store()
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(Action.StatesRead(half))
        assertEquals(1_200_000_000, store.state.usedBytes)
        store.after(Action.Disappeared)
        val whole = PhoneModelStates(mapOf(qwen.id to PhoneModelState.Ready))
        fake.states.value = whole
        store.send(Action.Task)
        store.receive(Action.StatesRead(whole))
        assertEquals("Qwen3.5 4B is ready.", store.state.note)
        assertEquals("the first model answers without another tap", qwen.id, store.state.inUse)
        store.after(Action.Disappeared)
    }

    /** A voice speaks on every phone, and never becomes the model that answers. */
    @Test fun aPhoneTheEngineIsNotMadeForStillOffersTheVoice() = runTest {
        val alba = PhoneModelOffer(PhoneModelCard.voices.single(), PhoneModelVerdict.Well, "Reads aloud.")
        fake.canRun = false
        fake.catalog = listOf(alba)
        val store = store()
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(Action.StatesRead(PhoneModelStates()))
        assertEquals(listOf(alba), store.state.offeredVoices)
        assertEquals("Not among the models", emptyList<PhoneModelOffer>(), store.state.offered(PhoneModelVerdict.Well))
        store.send(Action.StatesRead(PhoneModelStates(mapOf(alba.id to PhoneModelState.Checking))))
        store.send(Action.StatesRead(PhoneModelStates(mapOf(alba.id to PhoneModelState.Ready))))
        assertEquals("Alba is ready.", store.state.note)
        assertNull(store.state.inUse)
        store.after(Action.Disappeared)
    }

    // MARK: Downloads

    @Test fun aDownloadStartsOnWiFiAndPauseAndResumeReachTheLibrary() = runTest {
        val store = store(State(catalog = listOf(qwen)))
        store.after(Action.LoadTapped(qwen.id))
        val loading = mapOf(qwen.id to PhoneModelState.Loading(1_200_000_000, qwen.card.bytes))
        store.send(Action.StatesRead(PhoneModelStates(loading))) { it.copy(states = loading, usedBytes = 1_200_000_000) }
        store.after(Action.PauseTapped(qwen.id))
        val paused = mapOf(qwen.id to PhoneModelState.Paused(1_200_000_000, qwen.card.bytes))
        store.send(Action.StatesRead(PhoneModelStates(paused))) { it.copy(states = paused) }
        store.after(Action.ResumeTapped(qwen.id))
        assertEquals(listOf("load a false", "pause a", "resume a"), fake.calls)
    }

    @Test fun aSecondModelSaysWhomItWaitsFor() = runTest {
        val small = offer("Qwen3.5 0.8B", sha = "b")
        val now = PhoneModelStates(
            mapOf(qwen.id to PhoneModelState.Loading(1, 2), small.id to PhoneModelState.Loading(0, 2)),
            waitsFor = mapOf(small.id to "Qwen3.5 4B"),
        )
        store(State(catalog = listOf(qwen, small))).send(Action.StatesRead(now)) {
            it.copy(states = now.states, waitsFor = now.waitsFor, usedBytes = 1)
        }
    }

    @Test fun mobileDataAsksOnceWithTheSize() = runTest {
        val store = store(State(catalog = listOf(qwen), link = PhoneLink.Mobile))
        store.after(Action.LoadTapped(qwen.id)) { it.copy(askingMobile = qwen) }
        assertTrue("Nothing starts before the person says yes", fake.calls.isEmpty())
        store.after(Action.MobileDataAllowed(qwen.id)) { it.copy(askingMobile = null, allowedMobile = setOf(qwen.id)) }
        store.after(Action.LoadTapped(qwen.id))
        assertEquals("The same visit does not ask again", listOf("load a true", "load a true"), fake.calls)
    }

    @Test fun mobileDataCanBeRefused() = runTest {
        val store = store(State(catalog = listOf(qwen), link = PhoneLink.Mobile))
        store.send(Action.LoadTapped(qwen.id)) { it.copy(askingMobile = qwen) }
        store.after(Action.MobileDataRefused) { it.copy(askingMobile = null) }
        assertTrue(fake.calls.isEmpty())
    }

    @Test fun goingOnOnMobileDataAsksToo() = runTest {
        val paused = mapOf(qwen.id to PhoneModelState.Paused(1, qwen.card.bytes))
        store(State(catalog = listOf(qwen), states = paused, link = PhoneLink.Mobile))
            .after(Action.ResumeTapped(qwen.id)) { it.copy(askingMobile = qwen) }
        assertTrue(fake.calls.isEmpty())
    }

    // MARK: Delete and use

    @Test fun deleteAsksOnceAndSaysHowMuchSpaceComesBack() = runTest {
        val store = store(
            State(
                catalog = listOf(qwen), states = mapOf(qwen.id to PhoneModelState.Ready), usedBytes = qwen.card.bytes,
                freeBytes = 1_000_000_000, inUse = qwen.id,
            ),
        )
        store.send(Action.DeleteTapped(qwen.id)) { it.copy(confirmingDelete = qwen) }
        store.send(Action.DeleteConfirmed(qwen.id)) { it.copy(confirmingDelete = null) }
        store.receive(Action.Freed(qwen.id, "Qwen3.5 4B", qwen.card.bytes)) {
            it.copy(
                note = "Deleted Qwen3.5 4B. 2.7 GB is free again.", states = mapOf(qwen.id to PhoneModelState.None),
                usedBytes = 0, freeBytes = 3_700_000_000, inUse = null,
            )
        }
        store.finish()
        assertEquals(listOf("delete a"), fake.calls)
    }

    @Test fun deleteCanBeCancelled() = runTest {
        val store = store(State(catalog = listOf(qwen), states = mapOf(qwen.id to PhoneModelState.Ready)))
        store.send(Action.DeleteTapped(qwen.id)) { it.copy(confirmingDelete = qwen) }
        store.after(Action.DeleteCancelled) { it.copy(confirmingDelete = null) }
        assertTrue(fake.calls.isEmpty())
    }

    @Test fun aGoneFileLeavesTheList() = runTest {
        val store = store(State(catalog = listOf(qwen), states = mapOf(qwen.id to PhoneModelState.Failed(PhoneModelFailure.Gone))))
        store.send(Action.RemoveTapped(qwen.id))
        store.receive(Action.Removed(qwen.id)) { it.copy(states = mapOf(qwen.id to PhoneModelState.None)) }
        assertEquals(listOf("delete a"), fake.calls)
    }

    @Test fun deletingAFoundModelTakesItsCardAway() = runTest {
        val found = offer("Tiny", sha = "f", bytes = 1_000_000, isFound = true)
        val store = store(State(catalog = listOf(found), states = mapOf(found.id to PhoneModelState.Ready), usedBytes = 1_000_000))
        store.send(Action.DeleteConfirmed(found.id))
        store.receive(Action.Freed(found.id, "Tiny", 1_000_000)) {
            it.copy(note = "Deleted Tiny. 1 MB is free again.", catalog = emptyList(), states = emptyMap(), usedBytes = 0)
        }
    }

    @Test fun onlyAReadyModelCanBeTheOneInUse() = runTest {
        val small = offer("Qwen3.5 0.8B", sha = "b")
        val store = store(State(catalog = listOf(qwen, small), states = mapOf(qwen.id to PhoneModelState.Ready)))
        store.after(Action.UseTapped(small.id))
        store.after(Action.UseTapped(qwen.id)) { it.copy(inUse = qwen.id) }
        assertEquals(listOf("use a"), fake.calls)
    }

    // MARK: Search and found files

    @Test fun searchShowsResultsAndTheFormCheckAndNoResultsStates() = runTest {
        fake.search = PhoneAnswer.Success(listOf(hit))
        val store = store()
        store.send(Action.SearchTextChanged("q")) { it.copy(searchText = "q") }
        assertTrue(store.state.showsSearchHint)
        store.after(Action.SearchSubmitted)
        assertTrue("One letter is not a search", fake.calls.isEmpty())
        store.send(Action.SearchTextChanged("qwen")) { it.copy(searchText = "qwen") }
        store.send(Action.SearchSubmitted) { it.copy(isSearching = true) }
        store.receive(Action.SearchFinished(fake.search)) { it.copy(isSearching = false, hasSearched = true, searchResults = listOf(hit)) }
        fake.search = PhoneAnswer.Success(emptyList())
        store.send(Action.SearchSubmitted) { it.copy(isSearching = true, hasSearched = false, searchResults = emptyList()) }
        store.receive(Action.SearchFinished(fake.search)) { it.copy(isSearching = false, hasSearched = true) }
    }

    @Test fun aSearchRefusedForTheKeyShowsTheKeyField() = runTest {
        fake.search = PhoneAnswer.Failure(PhoneSearchFailure.WrongKey)
        val store = store(State(searchText = "qwen"))
        store.send(Action.SearchSubmitted) { it.copy(isSearching = true) }
        store.receive(Action.SearchFinished(fake.search)) {
            it.copy(isSearching = false, hasSearched = true, searchError = PhoneSearchFailure.WrongKey.words, showsKeyField = true)
        }
    }

    @Test fun aHitOpensItsFilesAndClosingStopsTheRead() = runTest {
        fake.details = PhoneAnswer.Success(details)
        val store = store()
        store.send(Action.HitTapped(hit)) { it.copy(detailsFor = hit, isLoadingDetails = true) }
        store.receive(Action.DetailsFinished(fake.details)) { it.copy(isLoadingDetails = false, details = details) }
        store.after(Action.DetailsDismissed) { it.copy(detailsFor = null, details = null) }
    }

    @Test fun filesStandInOrderWithTheFirstFittingOneOnTop() {
        fun file(name: String, bytes: Long, verdict: PhoneModelVerdict) = PhoneModelFile(name, bytes, name, verdict)
        val mixed = details.copy(
            files = listOf(
                file("big", 5, PhoneModelVerdict.No), file("slow", 3, PhoneModelVerdict.Slowly),
                file("bigger-well", 2, PhoneModelVerdict.Well), file("small-well", 1, PhoneModelVerdict.Well),
            ),
        )
        assertEquals(listOf("small-well", "bigger-well", "slow", "big"), mixed.filesInOrder.map { it.name })
    }

    @Test fun aFoundFileIsMadeKeptAndStartedLikeAnyOther() = runTest {
        val found = offer("Tiny", sha = "abc123", bytes = 1_000_000, isFound = true)
        fake.added = PhoneAnswer.Success(found)
        val store = store(State(detailsFor = hit, details = details))
        store.send(Action.FileTapped(file)) { it.copy(preparingFile = file.id) }
        store.receive(Action.FilePrepared(fake.added)) { State(catalog = listOf(found)) }
        store.finish()
        assertEquals(listOf("add ${hit.repo} ${file.name} ${details.commit}", "load abc123 false"), fake.calls)
    }

    @Test fun aFoundFileOnMobileDataAsksOnceWithTheSize() = runTest {
        val found = offer("Tiny", sha = "abc123", bytes = 1_000_000, isFound = true)
        fake.added = PhoneAnswer.Success(found)
        val store = store(State(detailsFor = hit, details = details, link = PhoneLink.Mobile))
        store.send(Action.FileTapped(file)) { it.copy(preparingFile = file.id) }
        store.receive(Action.FilePrepared(fake.added)) { State(catalog = listOf(found), link = PhoneLink.Mobile, askingMobile = found) }
        store.finish()
        assertEquals("Nothing starts before the person says yes", 1, fake.calls.size)
    }

    @Test fun aFileTooBigForThisPhoneHasNoDownload() = runTest {
        store(State(detailsFor = hit, details = details)).after(Action.FileTapped(file.copy(verdict = PhoneModelVerdict.No)))
        assertTrue(fake.calls.isEmpty())
    }

    // MARK: The key

    @Test fun aWrongKeySaysSoAndTheKeyNeverStandsInTheState() = runTest {
        fake.keyCheck = PhoneKeyCheck.WrongKey
        val store = store()
        store.after(Action.KeyEdited("  hf_test  ")) { it.copy(isKeySaved = true) }
        assertEquals("hf_test", store.withDependencies { shared(SharedKeys.huggingFaceAPIKey).value })
        assertFalse(store.state.toString().contains("hf_test"))
        store.send(Action.KeyCheckTapped) { it.copy(isCheckingKey = true) }
        store.receive(Action.KeyCheckFinished(PhoneKeyCheck.WrongKey)) { it.copy(isCheckingKey = false, keyCheck = PhoneKeyCheck.WrongKey) }
        store.after(Action.KeyEdited("")) { it.copy(isKeySaved = false, keyCheck = null) }
        assertNull(store.withDependencies { shared(SharedKeys.huggingFaceAPIKey).value })
    }

    // MARK: Words

    @Test fun theGroupsComeFromTheVerdictUntilAModelIsStarted() {
        val slow = offer("Slow", sha = "b", verdict = PhoneModelVerdict.Slowly)
        val state = State(catalog = listOf(qwen, slow))
        assertEquals(listOf(qwen), state.offered(PhoneModelVerdict.Well))
        assertEquals(listOf(slow), state.offered(PhoneModelVerdict.Slowly))
        assertTrue("A catalog alone is still nothing on the phone", state.onPhone.isEmpty())
        val started = state.copy(states = mapOf(qwen.id to PhoneModelState.Ready))
        assertTrue(started.offered(PhoneModelVerdict.Well).isEmpty())
        assertEquals(qwen.card.bytes, started.savedBytes(qwen.id))
    }

    @Test fun everyFailureSaysWhatHappenedAndWhatToDo() {
        val actions = mapOf(
            PhoneModelFailure.NoSpace(3_000_000_000, 1_000_000_000) to PhoneFailureAction.TryAgain,
            PhoneModelFailure.NeedsWiFi to PhoneFailureAction.UseMobileData,
            PhoneModelFailure.Offline to PhoneFailureAction.TryAgain,
            PhoneModelFailure.Gated("a/b") to PhoneFailureAction.OpenPage("a/b"),
            PhoneModelFailure.Gone to PhoneFailureAction.Remove,
            PhoneModelFailure.WrongFile to PhoneFailureAction.TryAgain,
        )
        for ((failure, action) in actions) {
            assertEquals(action, failure.action)
            assertTrue(failure.pageWords.isNotEmpty() && failure.actionTitle.isNotEmpty())
        }
        assertEquals("This needs 3.0 GB and this phone has 1.0 GB free. Free some space, then try again.", actions.keys.first().pageWords)
    }

    @Test fun sizesReadInPlainWords() {
        assertEquals("2.7 GB", PhoneBytes.text(2_700_000_000))
        assertEquals("533 MB", PhoneBytes.text(532_517_120))
        assertEquals("1.2 of 2.7 GB", PhoneBytes.progress(1_200_000_000, 2_700_000_000))
    }
}
