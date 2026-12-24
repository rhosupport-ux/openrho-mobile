package ai.opencode.feature.session

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.feature.session.sheet.asClientError
import ai.opencode.feature.session.sheet.clientResult
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.OpenCodeAutocompleteFile
import ai.opencode.server.model.OpenCodeDirectoryListing
import kotlin.time.Duration.Companion.milliseconds

/**
 * Reading the session's own folder: its folders and files, a search by name inside it, and the
 * file viewer. Read only.
 */
class FilesPageFeature : Reducer<FilesPageFeature.State, FilesPageFeature.Action> {
    sealed interface Listing {
        data object Loading : Listing
        data class Loaded(val listing: OpenCodeDirectoryListing) : Listing
        data class Failed(val message: String) : Listing
    }

    /** The search for the field's query; the last results stay while a newer query is on its way. */
    sealed interface Search {
        data object Idle : Search
        data class Searching(val files: List<OpenCodeAutocompleteFile>) : Search
        data class Results(val files: List<OpenCodeAutocompleteFile>) : Search
        data class Failed(val message: String) : Search
    }

    /** One row: a folder, a file, or a search hit. */
    data class Row(
        val kind: Kind,
        val path: String,
        val relativePath: String,
        val name: String,
        /** A hit's folder, under its name. */
        val folder: String? = null,
    ) {
        enum class Kind { Folder, File, Hit }
    }

    data class State(
        val server: OpenCodeServer,
        /** The session's folder: the top of the page, never left. */
        val root: String,
        /** Folders opened under the root, outermost first. */
        val routes: List<String> = emptyList(),
        val listings: Map<String, Listing> = emptyMap(),
        /** Loads slower than [loadingDelay]; the quiet spinner shows for these. */
        val slowLoads: Set<String> = emptySet(),
        /** Names that begin with a dot, behind the page's menu. */
        val showsHidden: Boolean = false,
        val query: String = "",
        val search: Search = Search.Idle,
        val searchGeneration: Int = 0,
    ) {
        val path: String get() = routes.lastOrNull() ?: root

        /** Something to search for: not only spaces. */
        val hasSearchQuery: Boolean get() = query.isNotBlank()

        /** The page's rows: folders first, then files, by name. A query replaces them with the hits. */
        fun rows(path: String): List<Row> {
            if (path == root && hasSearchQuery) {
                return search.shownFiles.filter { hit -> showsHidden || hit.relativePath.split('/', '\\').none { it.startsWith(".") } }
                    .map { Row(Row.Kind.Hit, it.absolutePath, it.relativePath, it.name, it.folder) }
            }
            val listing = (listings[path] as? Listing.Loaded)?.listing ?: return emptyList()
            val folders = listing.folders.filter(::isVisible).map {
                Row(Row.Kind.Folder, it, FilesPageFeature.relativePath(it, root), FilesPageFeature.name(it))
            }
            val files = listing.files.filter(::isVisible).map {
                Row(Row.Kind.File, it, FilesPageFeature.relativePath(it, root), FilesPageFeature.name(it))
            }
            return folders + files
        }

        fun isVisible(path: String): Boolean = showsHidden || !FilesPageFeature.name(path).startsWith(".")

        /** [path] is the session's folder or inside it. */
        fun contains(path: String): Boolean = FilesPageFeature.isInside(path, root)
    }

    sealed interface Action {
        data object Task : Action
        data class FolderAppeared(val path: String) : Action
        data class FolderTapped(val path: String) : Action
        /** The page's folder stack, from its back control. */
        data class RoutesChanged(val routes: List<String>) : Action
        data object BackTapped : Action
        data object RetryTapped : Action
        data object SearchRetryTapped : Action
        data class QueryChanged(val query: String) : Action
        data class ShowsHiddenChanged(val showsHidden: Boolean) : Action
        data class Listed(val path: String, val result: Result<OpenCodeDirectoryListing>) : Action
        data class LoadingIsSlow(val path: String) : Action
        /** The search's wait after the last letter is over. */
        data class SearchBegan(val generation: Int) : Action
        data class Searched(val generation: Int, val result: Result<List<OpenCodeAutocompleteFile>>) : Action
        data class AddToMessageTapped(val row: Row) : Action
        data class Delegate(val delegate: FilesPageFeature.Delegate) : Action
    }

    sealed interface Delegate {
        data class AddToMessage(val file: OpenCodeAutocompleteFile) : Delegate
        /** Back at the session's folder: the page closes. */
        data object Dismissed : Delegate
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        Action.Task -> if (state.listings[state.root] != null) Reduced(state) else load(state.root, state)
        is Action.FolderAppeared -> if (!state.contains(action.path) || state.listings[action.path] != null) {
            Reduced(state)
        } else {
            load(action.path, state)
        }
        is Action.FolderTapped -> {
            if (!state.contains(action.path) || state.path == action.path || action.path in state.routes) {
                Reduced(state)
            } else {
                val next = state.copy(routes = state.routes + action.path)
                if (next.listings[action.path] != null) Reduced(next) else load(action.path, next)
            }
        }
        is Action.RoutesChanged -> {
            // Never above the session's folder, whatever the stack hands back.
            val routes = action.routes.filter(state::contains)
            val next = state.copy(routes = routes)
            val path = routes.lastOrNull()
            if (path == null || next.listings[path] != null) Reduced(next) else load(path, next)
        }
        Action.BackTapped -> when {
            state.routes.isEmpty() -> Reduced(state, Effect.send(Action.Delegate(Delegate.Dismissed)))
            else -> Reduced(state.copy(routes = state.routes.dropLast(1)))
        }
        Action.RetryTapped -> load(state.path, state)
        Action.SearchRetryTapped -> if (!state.hasSearchQuery) Reduced(state) else search(state)
        is Action.QueryChanged -> search(state.copy(query = action.query))
        is Action.ShowsHiddenChanged -> Reduced(state.copy(showsHidden = action.showsHidden))
        is Action.Listed -> {
            val listing = action.result.fold(
                onSuccess = { Listing.Loaded(it) },
                onFailure = { Listing.Failed(it.asClientError().message) },
            )
            Reduced(
                state.copy(
                    listings = state.listings + (action.path to listing),
                    slowLoads = state.slowLoads - action.path,
                ),
                Effect.cancel(SlowID(action.path)),
            )
        }
        is Action.LoadingIsSlow -> if (state.listings[action.path] is Listing.Loading) {
            Reduced(state.copy(slowLoads = state.slowLoads + action.path))
        } else {
            Reduced(state)
        }
        is Action.SearchBegan -> if (action.generation != state.searchGeneration) {
            Reduced(state)
        } else {
            Reduced(state.copy(search = Search.Searching(state.search.shownFiles)))
        }
        is Action.Searched -> if (action.generation != state.searchGeneration) {
            // An answer to an older query never replaces a newer one.
            Reduced(state)
        } else {
            Reduced(
                state.copy(
                    search = action.result.fold(
                        onSuccess = { Search.Results(it) },
                        onFailure = { Search.Failed(it.asClientError().message) },
                    ),
                ),
            )
        }
        is Action.AddToMessageTapped -> Reduced(
            state,
            Effect.send(
                Action.Delegate(
                    Delegate.AddToMessage(
                        OpenCodeAutocompleteFile(
                            relativePath = action.row.relativePath,
                            absolutePath = action.row.path,
                            directory = state.root,
                        ),
                    ),
                ),
            ),
        )
        is Action.Delegate -> Reduced(state)
    }

    private fun load(path: String, state: State): Reduced<State, Action> {
        val client = dependency(OpenCodeClient)
        val clock = dependency(Clock)
        val server = state.server
        val next = state.copy(
            listings = state.listings + (path to Listing.Loading),
            slowLoads = state.slowLoads - path,
        )
        return Reduced(
            next,
            Effect.merge(
                Effect.run<Action> { send ->
                    send(Action.Listed(path, clientResult { client.listDirectory(server, path) }))
                }.cancellable(LoadID(path), cancelInFlight = true),
                Effect.run<Action> { send ->
                    clock.sleep(loadingDelay)
                    send(Action.LoadingIsSlow(path))
                }.cancellable(SlowID(path), cancelInFlight = true),
            ),
        )
    }

    private fun search(state: State): Reduced<State, Action> {
        val generation = state.searchGeneration + 1
        val query = state.query.trim()
        val next = state.copy(searchGeneration = generation)
        if (query.isEmpty()) return Reduced(next.copy(search = Search.Idle), Effect.cancel(SearchID))
        val client = dependency(OpenCodeClient)
        val clock = dependency(Clock)
        val server = next.server
        val root = next.root
        return Reduced(
            next,
            Effect.run<Action> { send ->
                clock.sleep(searchDelay)
                send(Action.SearchBegan(generation))
                send(Action.Searched(generation, clientResult { client.findFiles(server, root, query, searchLimit) }))
            }.cancellable(SearchID, cancelInFlight = true),
        )
    }

    private data class LoadID(val path: String)

    private data class SlowID(val path: String)

    private data object SearchID

    companion object {
        val loadingDelay = 300.milliseconds
        val searchDelay = 250.milliseconds
        const val searchLimit = 50

        /** The last component, with either separator. */
        fun name(path: String): String {
            val trimmed = path.trimEnd('/', '\\')
            val name = trimmed.substringAfterLast('/').substringAfterLast('\\')
            return name.ifEmpty { path }
        }

        /** [path] without the root's own prefix, for the file mention's description. */
        fun relativePath(path: String, root: String): String {
            if (path == root) return ""
            val separator = if (root.contains('\\')) "\\" else "/"
            val base = if (root.endsWith(separator)) root else root + separator
            return if (path.startsWith(base)) path.removePrefix(base) else name(path)
        }

        /** [path] is [root] or a folder below it, with either separator. */
        fun isInside(path: String, root: String): Boolean {
            val normalizedPath = path.replace('\\', '/')
            var normalizedRoot = root.replace('\\', '/')
            while (normalizedRoot.length > 1 && normalizedRoot.endsWith("/")) {
                normalizedRoot = normalizedRoot.dropLast(1)
            }
            val base = if (normalizedRoot.endsWith("/")) normalizedRoot else "$normalizedRoot/"
            val windows = root.contains('\\') || normalizedRoot.startsWith("//") ||
                (root.length >= 2 && root[0].isLetter() && root[1] == ':')
            return if (windows) {
                normalizedPath.equals(normalizedRoot, ignoreCase = true) || normalizedPath.startsWith(base, ignoreCase = true)
            } else {
                normalizedPath == normalizedRoot || normalizedPath.startsWith(base)
            }
        }
    }
}

/** The search's last results, kept while a newer query is on its way. */
private val FilesPageFeature.Search.shownFiles: List<OpenCodeAutocompleteFile>
    get() = when (this) {
        is FilesPageFeature.Search.Searching -> files
        is FilesPageFeature.Search.Results -> files
        FilesPageFeature.Search.Idle, is FilesPageFeature.Search.Failed -> emptyList()
    }
