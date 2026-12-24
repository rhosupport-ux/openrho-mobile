import ComposableArchitecture
import Foundation

/// Reading the session's own folder on the phone: its folders and files, a
/// search by name inside it, and the file viewer. Read only.
@Reducer
struct FilesPageFeature {
  nonisolated enum Listing: Equatable, Sendable {
    case loading
    case loaded(OpenCodeDirectoryListing)
    case failed(String)
  }

  /// The search for the field's query. The last results stay while a newer
  /// query is on its way, so the list never blanks between letters.
  nonisolated enum Search: Equatable, Sendable {
    case idle
    case searching([OpenCodeAutocompleteFile])
    case results([OpenCodeAutocompleteFile])
    case failed(String)

    var files: [OpenCodeAutocompleteFile] {
      switch self {
      case let .searching(files), let .results(files): files
      case .idle, .failed: []
      }
    }
  }

  /// One row: a folder, a file, or a search hit.
  nonisolated struct Row: Equatable, Identifiable, Sendable {
    nonisolated enum Kind: String, Equatable, Sendable {
      case folder, file, hit
    }

    var kind: Kind
    var path: String
    var relativePath: String
    var name: String
    /// A hit's folder, under its name.
    var folder: String?

    var id: String { path }
  }

  @ObservableState
  struct State: Equatable {
    var server: OpenCodeServer
    /// The session's folder: the top of the page, never left.
    var root: String
    /// Folders opened under the root, outermost first.
    var routes: [String] = []
    var listings: [String: Listing] = [:]
    /// Loads slower than `loadingDelay`; the quiet spinner shows for these.
    var slowLoads: Set<String> = []
    /// Names that begin with a dot, behind the page's menu.
    var showsHidden = false
    var query = ""
    var search: Search = .idle
    var searchGeneration = 0

    var path: String { routes.last ?? root }

    /// Something to search for: not only spaces.
    var hasSearchQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The page's rows: folders first, then files, by name. A query replaces
    /// them with the search's hits.
    func rows(for path: String) -> [Row] {
      if path == root, hasSearchQuery {
        return search.files.filter(isVisibleHit).map {
          Row(kind: .hit, path: $0.absolutePath, relativePath: $0.relativePath, name: $0.name, folder: $0.folder)
        }
      }
      guard case let .loaded(listing)? = listings[path] else { return [] }
      let folders = listing.folders.filter(isVisible).map {
        Row(kind: .folder, path: $0, relativePath: FilesPageFeature.relativePath(of: $0, in: root), name: ServerPath.name(of: $0), folder: nil)
      }
      let files = listing.files.filter(isVisible).map {
        Row(kind: .file, path: $0, relativePath: FilesPageFeature.relativePath(of: $0, in: root), name: ServerPath.name(of: $0), folder: nil)
      }
      return folders + files
    }

    /// A hit anywhere under a hidden folder is hidden too.
    private func isVisibleHit(_ file: OpenCodeAutocompleteFile) -> Bool {
      showsHidden || !file.relativePath.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains { $0.hasPrefix(".") }
    }

    func isVisible(_ path: String) -> Bool {
      showsHidden || !ServerPath.name(of: path).hasPrefix(".")
    }

    /// `path` is the session's folder or inside it.
    func contains(_ path: String) -> Bool { FilesPageFeature.isInside(path, root: root) }
  }

  enum Action: BindableAction, Equatable {
    case binding(BindingAction<State>)
    case task
    case folderAppeared(String)
    case folderTapped(String)
    /// The page's navigation stack, from its binding.
    case routesChanged([String])
    case retryTapped
    case searchRetryTapped
    case listed(String, Result<OpenCodeDirectoryListing, OpenCodeClientError>)
    case loadingIsSlow(String)
    /// The search's wait after the last letter is over.
    case searchBegan(Int)
    case searched(generation: Int, Result<[OpenCodeAutocompleteFile], OpenCodeClientError>)
    case addToMessageTapped(Row)
    case delegate(Delegate)

    @CasePathable
    enum Delegate: Equatable {
      case addToMessage(OpenCodeAutocompleteFile)
    }
  }

  nonisolated enum CancelID: Hashable, Sendable {
    case load(String), slow(String), search
  }

  static let loadingDelay: Duration = .milliseconds(300)
  static let searchDelay: Duration = .milliseconds(250)
  static let searchLimit = 50

  @Dependency(\.openCodeClient) var openCodeClient
  @Dependency(\.continuousClock) var clock

  var body: some Reducer<State, Action> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .task:
        guard state.listings[state.root] == nil else { return .none }
        return load(state.root, &state)

      case let .folderAppeared(path):
        guard state.contains(path), state.listings[path] == nil else { return .none }
        return load(path, &state)

      case let .folderTapped(path):
        guard state.contains(path), state.path != path, !state.routes.contains(path) else { return .none }
        state.routes.append(path)
        guard state.listings[path] == nil else { return .none }
        return load(path, &state)

      case let .routesChanged(routes):
        // Never above the session's folder, whatever the stack hands back.
        state.routes = routes.filter(state.contains)
        guard let path = state.routes.last, state.listings[path] == nil else { return .none }
        return load(path, &state)

      case .retryTapped:
        return load(state.path, &state)

      case .searchRetryTapped:
        guard state.hasSearchQuery else { return .none }
        return search(&state)

      case let .listed(path, result):
        switch result {
        case let .success(listing):
          state.listings[path] = .loaded(listing)
        case let .failure(error):
          state.listings[path] = .failed(error.message)
        }
        state.slowLoads.remove(path)
        return .cancel(id: CancelID.slow(path))

      case let .loadingIsSlow(path):
        guard case .loading? = state.listings[path] else { return .none }
        state.slowLoads.insert(path)
        return .none

      case .binding(\.query):
        return search(&state)

      case let .searchBegan(generation):
        guard generation == state.searchGeneration else { return .none }
        state.search = .searching(state.search.files)
        return .none

      case let .searched(generation, result):
        // An answer to an older query never replaces a newer one.
        guard generation == state.searchGeneration else { return .none }
        switch result {
        case let .success(files):
          state.search = .results(files)
        case let .failure(error):
          state.search = .failed(error.message)
        }
        return .none

      case let .addToMessageTapped(row):
        return .send(.delegate(.addToMessage(OpenCodeAutocompleteFile(
          relativePath: row.relativePath,
          absolutePath: row.path,
          directory: state.root
        ))))

      case .binding, .delegate:
        return .none
      }
    }
  }

  private func load(_ path: String, _ state: inout State) -> Effect<Action> {
    state.listings[path] = .loading
    state.slowLoads.remove(path)
    let server = state.server
    let clock = clock
    let read: Effect<Action> = .run { send in
      do throws(OpenCodeClientError) {
        let listing = try await openCodeClient.listDirectory(server, path)
        guard !Task.isCancelled else { return }
        await send(.listed(path, .success(listing)))
      } catch {
        guard !Task.isCancelled else { return }
        await send(.listed(path, .failure(error)))
      }
    }
    .cancellable(id: CancelID.load(path), cancelInFlight: true)
    let slow: Effect<Action> = .run { send in
      do {
        try await clock.sleep(for: Self.loadingDelay)
      } catch {
        return
      }
      guard !Task.isCancelled else { return }
      await send(.loadingIsSlow(path))
    }
    .cancellable(id: CancelID.slow(path), cancelInFlight: true)
    return .merge(read, slow)
  }

  private func search(_ state: inout State) -> Effect<Action> {
    state.searchGeneration += 1
    let generation = state.searchGeneration
    let query = state.query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else {
      state.search = .idle
      return .cancel(id: CancelID.search)
    }
    let server = state.server
    let root = state.root
    let clock = clock
    return .run { send in
      do {
        try await clock.sleep(for: Self.searchDelay)
      } catch {
        return
      }
      await send(.searchBegan(generation))
      do throws(OpenCodeClientError) {
        let files = try await openCodeClient.findFiles(server, root, query, Self.searchLimit)
        guard !Task.isCancelled else { return }
        await send(.searched(generation: generation, .success(files)))
      } catch {
        guard !Task.isCancelled else { return }
        await send(.searched(generation: generation, .failure(error)))
      }
    }
    .cancellable(id: CancelID.search, cancelInFlight: true)
  }
}

extension FilesPageFeature {
  /// `path` without the root's own prefix, for the file mention's description.
  nonisolated static func relativePath(of path: String, in root: String) -> String {
    guard path != root else { return "" }
    let separator = ServerPath.isWindows(root) ? "\\" : "/"
    let base = root.hasSuffix(separator) ? root : root + separator
    guard path.hasPrefix(base) else { return ServerPath.name(of: path) }
    return String(path.dropFirst(base.count))
  }

  /// `path` is `root` or a folder below it, with either separator.
  nonisolated static func isInside(_ path: String, root: String) -> Bool {
    let normalizedPath = path.replacingOccurrences(of: "\\", with: "/")
    var normalizedRoot = root.replacingOccurrences(of: "\\", with: "/")
    while normalizedRoot.count > 1, normalizedRoot.hasSuffix("/") {
      normalizedRoot.removeLast()
    }
    let base = normalizedRoot.hasSuffix("/") ? normalizedRoot : normalizedRoot + "/"
    if ServerPath.isWindows(root) {
      return normalizedPath.lowercased() == normalizedRoot.lowercased()
        || normalizedPath.lowercased().hasPrefix(base.lowercased())
    }
    return normalizedPath == normalizedRoot || normalizedPath.hasPrefix(base)
  }
}
