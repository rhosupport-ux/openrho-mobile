package ai.opencode.feature.session

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DependencyValues
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.dependencies.UuidClient
import ai.opencode.core.store.PresentationAction
import ai.opencode.core.store.TestStore
import ai.opencode.feature.composer.AutocompleteItem
import ai.opencode.feature.session.FilesPageFeature.Listing
import ai.opencode.feature.session.FilesPageFeature.Search
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.Harness
import ai.opencode.feature.session.SessionTestSupport.LockIsolated
import ai.opencode.feature.session.SessionTestSupport.append
import ai.opencode.feature.session.SessionTestSupport.increment
import ai.opencode.feature.session.SessionTestSupport.receive
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.feature.session.SessionTestSupport.testSession
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.OpenCodeAutocompleteFile
import ai.opencode.server.model.OpenCodeDirectoryListing
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.time.Duration.Companion.milliseconds

/** Reading the session's own folder: opening, going in and out, the search, a failure and the message. */
class FilesPageTests {
    private val server = OpenCodeServer(url = "http://localhost:9", username = "", password = "")
    private val root = "/srv/code/app"
    private val sources = "$root/Sources"

    private fun listing(directory: String, folders: List<String> = emptyList(), files: List<String> = emptyList()) =
        OpenCodeDirectoryListing(directory = directory, folders = folders, files = files)

    private fun file(relative: String) = OpenCodeAutocompleteFile(relativePath = relative, absolutePath = "$root/$relative", directory = root)

    private fun Harness.filesStore(
        state: FilesPageFeature.State,
        clock: Clock = TestClock(),
        block: DependencyValues.Builder.() -> Unit = {},
    ): TestStore<FilesPageFeature.State, FilesPageFeature.Action> = store(state, { FilesPageFeature() }) {
        this[Clock] = clock
        block()
    }

    @Test fun openingReadsTheSessionsFolderAndListsFoldersThenFiles() = sessionTest { h ->
        val reads = LockIsolated(listOf<String?>())
        val expected = listing(root, folders = listOf(sources), files = listOf("$root/README.md"))
        val store = h.filesStore(FilesPageFeature.State(server, root)) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(listDirectory = { _, path ->
                reads.append(path)
                expected
            })
        }
        store.send(FilesPageFeature.Action.Task) {
            it.copy(listings = it.listings + (root to Listing.Loading))
        }
        store.receive(FilesPageFeature.Action.Listed::class, update = {
            it.copy(listings = it.listings + (root to Listing.Loaded(expected)))
        })
        assertEquals(listOf<String?>(root), reads.value)
        assertEquals(listOf("Sources", "README.md"), store.state.rows(root).map { it.name })
        assertEquals(
            listOf(FilesPageFeature.Row.Kind.Folder, FilesPageFeature.Row.Kind.File),
            store.state.rows(root).map { it.kind },
        )
        store.finish()
    }

    @Test fun theQuietSpinnerShowsOnlyOnceTheLoadIsSlow() = sessionTest { h ->
        val clock = TestClock()
        val gate = CompletableDeferred<Unit>()
        val store = h.filesStore(FilesPageFeature.State(server, root), clock) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(listDirectory = { _, _ ->
                gate.await()
                listing(root)
            })
        }
        store.send(FilesPageFeature.Action.Task) {
            it.copy(listings = it.listings + (root to Listing.Loading))
        }
        clock.advance(299.milliseconds)
        assertTrue(store.state.slowLoads.isEmpty())
        clock.advance(1.milliseconds)
        store.receive(FilesPageFeature.Action.LoadingIsSlow::class, update = {
            it.copy(slowLoads = it.slowLoads + root)
        })
        gate.complete(Unit)
        store.receive(FilesPageFeature.Action.Listed::class, update = {
            it.copy(listings = it.listings + (root to Listing.Loaded(listing(root))), slowLoads = emptySet())
        })
        store.finish()
    }

    @Test fun goingIntoAFolderAndBackNeverGoesAboveTheRoot() = sessionTest { h ->
        val state = FilesPageFeature.State(server, root).copy(
            listings = mapOf(root to Listing.Loaded(listing(root, folders = listOf(sources)))),
        )
        val store = h.filesStore(state) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(listDirectory = { _, path -> listing(path ?: root) })
        }
        store.send(FilesPageFeature.Action.FolderTapped(sources)) {
            it.copy(routes = listOf(sources), listings = it.listings + (sources to Listing.Loading))
        }
        store.receive(FilesPageFeature.Action.Listed::class, update = {
            it.copy(listings = it.listings + (sources to Listing.Loaded(listing(sources))))
        })
        assertEquals(sources, store.state.path)
        // Back, from the page's own stack.
        store.send(FilesPageFeature.Action.RoutesChanged(emptyList())) { it.copy(routes = emptyList()) }
        // A path above the session's folder never enters the stack.
        store.send(FilesPageFeature.Action.RoutesChanged(listOf("/etc"))) { it }
        // Nor can the root be opened as a folder under itself.
        store.send(FilesPageFeature.Action.FolderTapped(root)) { it }
        assertEquals(emptyList<String>(), store.state.routes)
        assertEquals(root, store.state.path)
        store.send(FilesPageFeature.Action.BackTapped) { it }
        store.receive(FilesPageFeature.Action.Delegate::class) { it }
        store.finish()
    }

    @Test fun aFolderThatFailsSaysWhyAndOffersTryAgain() = sessionTest { h ->
        val attempts = LockIsolated(0)
        val store = h.filesStore(FilesPageFeature.State(server, root)) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(listDirectory = { _, _ ->
                if (attempts.increment() == 1) throw OpenCodeClientError(OpenCodeClientError.UNREACHABLE_MESSAGE)
                listing(root)
            })
        }
        store.send(FilesPageFeature.Action.Task) {
            it.copy(listings = it.listings + (root to Listing.Loading))
        }
        store.receive(FilesPageFeature.Action.Listed::class, update = {
            it.copy(listings = it.listings + (root to Listing.Failed(OpenCodeClientError.UNREACHABLE_MESSAGE)))
        })
        assertTrue(store.state.rows(root).isEmpty())
        store.send(FilesPageFeature.Action.RetryTapped) {
            it.copy(listings = it.listings + (root to Listing.Loading))
        }
        store.receive(FilesPageFeature.Action.Listed::class, update = {
            it.copy(listings = it.listings + (root to Listing.Loaded(listing(root))))
        })
        assertEquals(2, attempts.value)
        store.finish()
    }

    @Test fun aHitInsideAHiddenFolderIsHiddenToo() {
        val state = FilesPageFeature.State(server, root, query = "config", search = Search.Results(listOf(file(".git/config"), file("App/config.json"))))
        assertEquals(listOf("config.json"), state.rows(root).map { it.name })
        assertEquals(2, state.copy(showsHidden = true).rows(root).size)
    }

    @Test fun hiddenNamesStayBehindTheSwitch() = sessionTest { h ->
        val state = FilesPageFeature.State(server, root).copy(
            listings = mapOf(
                root to Listing.Loaded(
                    listing(root, folders = listOf("$root/.build", sources), files = listOf("$root/README.md", "$root/.env")),
                ),
            ),
        )
        assertEquals(listOf("Sources", "README.md"), state.rows(root).map { it.name })
        assertEquals(listOf(".build", "Sources", "README.md", ".env"), state.copy(showsHidden = true).rows(root).map { it.name })
    }

    @Test fun searchWaitsForTheLastLetterAndAnOldAnswerNeverReplacesANewerOne() = sessionTest { h ->
        val clock = TestClock()
        val queries = LockIsolated(listOf<String>())
        val gate = CompletableDeferred<Unit>()
        val state = FilesPageFeature.State(server, root).copy(
            listings = mapOf(root to Listing.Loaded(listing(root, files = listOf("$root/README.md")))),
        )
        val store = h.filesStore(state, clock) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(findFiles = { _, directory, query, _ ->
                queries.append(query)
                if (query == "read") gate.await()
                listOf(OpenCodeAutocompleteFile("Sources/$query.swift", "$root/Sources/$query.swift", directory))
            })
        }
        store.send(FilesPageFeature.Action.QueryChanged("read")) {
            it.copy(query = "read", searchGeneration = 1)
        }
        clock.advance(250.milliseconds)
        store.receive(FilesPageFeature.Action.SearchBegan::class, update = {
            it.copy(search = Search.Searching(emptyList()))
        })
        // The next letter comes while the first answer is on its way.
        store.send(FilesPageFeature.Action.QueryChanged("readme")) {
            it.copy(query = "readme", searchGeneration = 2)
        }
        clock.advance(250.milliseconds)
        store.receive(FilesPageFeature.Action.SearchBegan::class, update = {
            it.copy(search = Search.Searching(emptyList()))
        })
        store.receive(FilesPageFeature.Action.Searched::class, update = {
            it.copy(
                search = Search.Results(
                    listOf(OpenCodeAutocompleteFile("Sources/readme.swift", "$root/Sources/readme.swift", root)),
                ),
            )
        })
        assertEquals(listOf("read", "readme"), queries.value)
        assertEquals(listOf("readme.swift"), store.state.rows(root).map { it.name })
        assertEquals("Sources", store.state.rows(root).first().folder)
        // The answer to the older query arrives late and changes nothing.
        store.send(FilesPageFeature.Action.Searched(1, Result.success(listOf(file("Sources/read.swift"))))) { it }
        assertEquals(listOf("readme.swift"), store.state.rows(root).map { it.name })
        gate.complete(Unit)
        store.finish()
    }

    @Test fun aSearchThatFindsNothingSaysSo() = sessionTest { h ->
        val clock = TestClock()
        val store = h.filesStore(FilesPageFeature.State(server, root), clock) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(findFiles = { _, _, _, _ -> emptyList() })
        }
        store.send(FilesPageFeature.Action.QueryChanged("zzz")) {
            it.copy(query = "zzz", searchGeneration = 1)
        }
        clock.advance(250.milliseconds)
        store.receive(FilesPageFeature.Action.SearchBegan::class, update = {
            it.copy(search = Search.Searching(emptyList()))
        })
        store.receive(FilesPageFeature.Action.Searched::class, update = {
            it.copy(search = Search.Results(emptyList()))
        })
        assertTrue(store.state.rows(root).isEmpty())
        store.finish()
    }

    @Test fun aSearchThatFailsOffersTryAgain() = sessionTest { h ->
        val clock = TestClock()
        val attempts = LockIsolated(0)
        val store = h.filesStore(FilesPageFeature.State(server, root), clock) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(findFiles = { _, _, _, _ ->
                if (attempts.increment() == 1) throw OpenCodeClientError(OpenCodeClientError.UNREACHABLE_MESSAGE)
                emptyList()
            })
        }
        store.send(FilesPageFeature.Action.QueryChanged("read")) {
            it.copy(query = "read", searchGeneration = 1)
        }
        clock.advance(250.milliseconds)
        store.receive(FilesPageFeature.Action.SearchBegan::class, update = {
            it.copy(search = Search.Searching(emptyList()))
        })
        store.receive(FilesPageFeature.Action.Searched::class, update = {
            it.copy(search = Search.Failed(OpenCodeClientError.UNREACHABLE_MESSAGE))
        })
        store.send(FilesPageFeature.Action.SearchRetryTapped) { it.copy(searchGeneration = 2) }
        clock.advance(250.milliseconds)
        store.receive(FilesPageFeature.Action.SearchBegan::class, update = {
            it.copy(search = Search.Searching(emptyList()))
        })
        store.receive(FilesPageFeature.Action.Searched::class, update = {
            it.copy(search = Search.Results(emptyList()))
        })
        assertEquals(2, attempts.value)
        store.finish()
    }

    @Test fun aLongPressAddsTheFilesPathToTheMessage() = sessionTest { h ->
        val row = FilesPageFeature.Row(
            kind = FilesPageFeature.Row.Kind.File,
            path = "$root/Sources/App.swift",
            relativePath = "Sources/App.swift",
            name = "App.swift",
        )
        val store = h.filesStore(FilesPageFeature.State(server, root))
        store.send(FilesPageFeature.Action.AddToMessageTapped(row)) { it }
        store.receive(
            matches = {
                it is FilesPageFeature.Action.Delegate &&
                    it.delegate == FilesPageFeature.Delegate.AddToMessage(file("Sources/App.swift"))
            },
            description = "delegate.addToMessage",
        ) { it }
        store.finish()
    }

    @Test fun theSessionsMenuOpensFilesOnItsOwnFolder() = sessionTest { h ->
        val state = h.makeState(session = testSession(directory = root))
        val store = h.store(state)
        store.send(Action.FilesPageTapped) {
            it.copy(filesPage = FilesPageFeature.State(server = server, root = root))
        }
        assertEquals(root, store.state.filesPage?.root)
        store.finish()
    }

    @Test fun addingAFileToTheMessagePutsAChipInIt() = sessionTest { h ->
        val state = h.makeState(session = testSession(directory = root)).copy(
            filesPage = FilesPageFeature.State(server = server, root = root),
        )
        val store = h.store(state) {
            this[UuidClient] = UuidClient.incrementing()
        }
        store.exhaustive = false
        val mention = file("Sources/App.swift")
        store.send(Action.FilesPage(PresentationAction.Presented(FilesPageFeature.Action.Delegate(FilesPageFeature.Delegate.AddToMessage(mention)))))
        assertNull(store.state.filesPage)
        assertEquals("@App.swift ", store.state.draft)
        assertEquals(1, store.state.autocomplete.chips.size)
        assertEquals(AutocompleteItem.Payload.File(mention), store.state.autocomplete.chips.first().item.payload)
        assertEquals(1, store.state.composerFocusRequest)
        store.finish()
    }
}
