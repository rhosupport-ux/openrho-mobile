import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
struct FilesPageTests {
  private let server = OpenCodeServer(url: "http://localhost:9", username: "", password: "")
  private let root = "/srv/code/app"
  private let sources = "/srv/code/app/Sources"

  private nonisolated func listing(_ directory: String, folders: [String] = [], files: [String] = []) -> OpenCodeDirectoryListing {
    OpenCodeDirectoryListing(directory: directory, folders: folders, files: files)
  }

  private nonisolated func file(_ relativePath: String) -> OpenCodeAutocompleteFile {
    OpenCodeAutocompleteFile(relativePath: relativePath, absolutePath: root + "/" + relativePath, directory: root)
  }

  // MARK: Opening

  @Test func openingReadsTheSessionsFolderAndListsFoldersThenFiles() async {
    let reads = LockIsolated<[String?]>([])
    let store = TestStore(initialState: FilesPageFeature.State(server: server, root: root)) {
      FilesPageFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.openCodeClient.listDirectory = { _, path in
        reads.withValue { $0.append(path) }
        return self.listing(self.root, folders: [self.sources], files: [self.root + "/README.md"])
      }
    }
    await store.send(.task) {
      $0.listings[self.root] = .loading
    }
    await store.receive(\.listed) {
      $0.listings[self.root] = .loaded(self.listing(self.root, folders: [self.sources], files: [self.root + "/README.md"]))
    }
    #expect(reads.value == [self.root])
    #expect(store.state.path == self.root)
    #expect(store.state.rows(for: self.root).map(\.name) == ["Sources", "README.md"])
    #expect(store.state.rows(for: self.root).map(\.kind) == [.folder, .file])
  }

  @Test func theQuietSpinnerShowsOnlyOnceTheLoadIsSlow() async {
    let clock = TestClock()
    let gate = AsyncStream<Void>.makeStream()
    let store = TestStore(initialState: FilesPageFeature.State(server: server, root: root)) {
      FilesPageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.openCodeClient.listDirectory = { _, _ in
        for await _ in gate.stream { break }
        return self.listing(self.root)
      }
    }
    await store.send(.task) {
      $0.listings[self.root] = .loading
    }
    await clock.advance(by: .milliseconds(299))
    #expect(store.state.slowLoads.isEmpty)
    await clock.advance(by: .milliseconds(1))
    await store.receive(\.loadingIsSlow) {
      $0.slowLoads.insert(self.root)
    }
    gate.continuation.finish()
    await store.receive(\.listed) {
      $0.listings[self.root] = .loaded(self.listing(self.root))
    }
    #expect(store.state.slowLoads.isEmpty)
  }

  // MARK: Folders

  @Test func goingIntoAFolderAndBackNeverGoesAboveTheRoot() async {
    var state = FilesPageFeature.State(server: server, root: root)
    state.listings[root] = .loaded(listing(root, folders: [sources], files: []))
    let store = TestStore(initialState: state) {
      FilesPageFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.openCodeClient.listDirectory = { _, path in self.listing(path ?? self.root) }
    }
    await store.send(.folderTapped(self.sources)) {
      $0.routes = [self.sources]
      $0.listings[self.sources] = .loading
    }
    await store.receive(\.listed) {
      $0.listings[self.sources] = .loaded(self.listing(self.sources))
    }
    #expect(store.state.path == self.sources)
    // Back, from the stack's own binding.
    await store.send(.routesChanged([])) {
      $0.routes = []
    }
    #expect(store.state.path == self.root)
    // A path above the chat's folder never enters the stack.
    await store.send(.routesChanged(["/etc"])) {
      $0.routes = []
    }
    // Nor can the root be opened as a folder under itself.
    await store.send(.folderTapped(self.root))
    #expect(store.state.routes.isEmpty)
    #expect(store.state.path == self.root)
  }

  @Test func aFolderThatFailsSaysWhyAndOffersTryAgain() async {
    let attempts = LockIsolated(0)
    let store = TestStore(initialState: FilesPageFeature.State(server: server, root: root)) {
      FilesPageFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.openCodeClient.listDirectory = { _, _ throws(OpenCodeClientError) in
        if attempts.withValue({ $0 += 1; return $0 }) == 1 {
          throw OpenCodeClientError(message: OpenCodeClientError.unreachableMessage)
        }
        return self.listing(self.root)
      }
    }
    await store.send(.task) {
      $0.listings[self.root] = .loading
    }
    await store.receive(\.listed) {
      $0.listings[self.root] = .failed(OpenCodeClientError.unreachableMessage)
    }
    #expect(store.state.rows(for: self.root).isEmpty)
    await store.send(.retryTapped) {
      $0.listings[self.root] = .loading
    }
    await store.receive(\.listed) {
      $0.listings[self.root] = .loaded(self.listing(self.root))
    }
    #expect(attempts.value == 2)
  }

  @Test func hiddenNamesStayBehindTheSwitch() {
    var state = FilesPageFeature.State(server: server, root: root)
    state.listings[root] = .loaded(listing(
      root,
      folders: [root + "/.build", sources],
      files: [root + "/README.md", root + "/.env"]
    ))
    #expect(state.rows(for: root).map(\.name) == ["Sources", "README.md"])
    state.showsHidden = true
    #expect(state.rows(for: root).map(\.name) == [".build", "Sources", "README.md", ".env"])
  }

  @Test func aHitInsideAHiddenFolderIsHiddenToo() {
    var state = FilesPageFeature.State(server: server, root: root)
    state.query = "config"
    state.search = .results([file(".git/config"), file("App/config.json")])
    #expect(state.rows(for: root).map(\.name) == ["config.json"])
    state.showsHidden = true
    #expect(state.rows(for: root).count == 2)
  }

  // MARK: Search

  @Test func searchWaitsForTheLastLetterAndAnOldAnswerNeverReplacesANewerOne() async {
    let clock = TestClock()
    let queries = LockIsolated<[String]>([])
    let gate = AsyncStream<Void>.makeStream()
    var state = FilesPageFeature.State(server: server, root: root)
    state.listings[root] = .loaded(listing(root, files: [root + "/README.md"]))
    let store = TestStore(initialState: state) {
      FilesPageFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.openCodeClient.findFiles = { _, directory, query, _ throws(OpenCodeClientError) in
        queries.withValue { $0.append(query) }
        if query == "read" {
          for await _ in gate.stream { break }
          if Task.isCancelled { throw OpenCodeClientError(message: OpenCodeClientError.unreachableMessage) }
        }
        return [OpenCodeAutocompleteFile(relativePath: "Sources/\(query).swift", absolutePath: "/srv/code/app/Sources/\(query).swift", directory: directory)]
      }
    }
    await store.send(\.binding.query, "read") {
      $0.query = "read"
      $0.searchGeneration = 1
    }
    await clock.advance(by: .milliseconds(250))
    await store.receive(\.searchBegan) {
      $0.search = .searching([])
    }
    // The next letter comes while the first answer is on its way.
    await store.send(\.binding.query, "readme") {
      $0.query = "readme"
      $0.searchGeneration = 2
    }
    await clock.advance(by: .milliseconds(250))
    await store.receive(\.searchBegan) {
      $0.search = .searching([])
    }
    await store.receive(\.searched) {
      $0.search = .results([OpenCodeAutocompleteFile(relativePath: "Sources/readme.swift", absolutePath: "/srv/code/app/Sources/readme.swift", directory: self.root)])
    }
    #expect(queries.value == ["read", "readme"])
    #expect(store.state.rows(for: self.root).map(\.name) == ["readme.swift"])
    #expect(store.state.rows(for: self.root).first?.folder == "Sources")
    // The answer to the older query arrives late and changes nothing.
    await store.send(.searched(generation: 1, .success([self.file("Sources/read.swift")])))
    #expect(store.state.rows(for: self.root).map(\.name) == ["readme.swift"])
    gate.continuation.finish()
  }

  @Test func aSearchThatFindsNothingSaysSo() async {
    let store = TestStore(initialState: FilesPageFeature.State(server: server, root: root)) {
      FilesPageFeature()
    } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.openCodeClient.findFiles = { _, _, _, _ in [] }
    }
    await store.send(\.binding.query, "zzz") {
      $0.query = "zzz"
      $0.searchGeneration = 1
    }
    await store.receive(\.searchBegan) {
      $0.search = .searching([])
    }
    await store.receive(\.searched) {
      $0.search = .results([])
    }
    #expect(store.state.rows(for: self.root).isEmpty)
  }

  @Test func aSearchThatFailsOffersTryAgain() async {
    let attempts = LockIsolated(0)
    let store = TestStore(initialState: FilesPageFeature.State(server: server, root: root)) {
      FilesPageFeature()
    } withDependencies: {
      $0.continuousClock = ImmediateClock()
      $0.openCodeClient.findFiles = { _, _, _, _ throws(OpenCodeClientError) in
        if attempts.withValue({ $0 += 1; return $0 }) == 1 { throw OpenCodeClientError(message: OpenCodeClientError.unreachableMessage) }
        return []
      }
    }
    await store.send(\.binding.query, "read") {
      $0.query = "read"
      $0.searchGeneration = 1
    }
    await store.receive(\.searchBegan) {
      $0.search = .searching([])
    }
    await store.receive(\.searched) {
      $0.search = .failed(OpenCodeClientError.unreachableMessage)
    }
    await store.send(.searchRetryTapped) {
      $0.searchGeneration = 2
    }
    await store.receive(\.searchBegan) {
      $0.search = .searching([])
    }
    await store.receive(\.searched) {
      $0.search = .results([])
    }
    #expect(attempts.value == 2)
  }

  // MARK: The message

  @Test func aLongPressAddsTheFilesPathToTheMessage() async {
    let row = FilesPageFeature.Row(
      kind: .file,
      path: root + "/Sources/App.swift",
      relativePath: "Sources/App.swift",
      name: "App.swift",
      folder: nil
    )
    let store = TestStore(initialState: FilesPageFeature.State(server: server, root: root)) {
      FilesPageFeature()
    }
    await store.send(.addToMessageTapped(row))
    await store.receive(.delegate(.addToMessage(file("Sources/App.swift"))))
    #expect(store.state.root == self.root)
  }

  // MARK: The session

  private var session: OpenCodeSession {
    OpenCodeSession(id: "ses_files", title: "Files", projectID: "p", directory: root, updatedAt: .distantPast)
  }

  @Test func theSessionsMenuOpensFilesOnItsOwnFolder() async {
    let store = TestStore(initialState: SessionFeature.State(server: server, session: session)) {
      SessionFeature()
    }
    await store.send(.filesPageTapped) {
      $0.activePicker = .files
      $0.filesPage = FilesPageFeature.State(server: self.server, root: self.root)
    }
    #expect(store.state.filesPage?.root == self.root)
  }

  @Test func addingAFileToTheMessagePutsAChipInIt() async {
    var state = SessionFeature.State(server: server, session: session)
    state.activePicker = .files
    state.filesPage = FilesPageFeature.State(server: server, root: root)
    let store = TestStore(initialState: state) {
      SessionFeature()
    } withDependencies: {
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    let file = OpenCodeAutocompleteFile(relativePath: "Sources/App.swift", absolutePath: root + "/Sources/App.swift", directory: root)
    await store.send(.filesPage(.presented(.delegate(.addToMessage(file)))))
    #expect(store.state.activePicker == nil)
    #expect(store.state.draft == "@App.swift ")
    #expect(store.state.autocomplete.chips.map(\.item.payload) == [.file(file)])
    #expect(store.state.focusComposerAfterFilesPage)
    await store.send(.projectPickerDismissed)
    #expect(store.state.filesPage == nil)
    #expect(!store.state.focusComposerAfterFilesPage)
    #expect(store.state.composerFocusRequest == 1)
  }
}
