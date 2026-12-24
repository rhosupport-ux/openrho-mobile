import ComposableArchitecture
import Foundation
import Sharing
import Testing
@testable import OpenCode

/// Settings › Models on this iPhone: the read, the downloads, the two
/// questions, the search, the gated model and its key, and the states that
/// arrive while the page is closed.
@MainActor
struct PhoneModelsTests {
  // MARK: Fixtures

  private func offer(
    _ name: String = "Qwen3.5 4B",
    sha: String = "a",
    bytes: Int64 = 2_700_000_000,
    verdict: PhoneModelVerdict = .well,
    usesTools: Bool = true
  ) -> PhoneModelOffer {
    PhoneModelOffer(
      card: PhoneModelCard(
        name: name, maker: "Alibaba", country: "China", licence: "Apache-2.0",
        repo: "unsloth/\(sha)-GGUF", commit: "commit-\(sha)", file: "\(sha).gguf",
        bytes: bytes, sha256: sha, usesTools: usesTools
      ),
      verdict: verdict,
      purpose: "Writes and checks code on the phone."
    )
  }

  /// What the page's client answers, with every call kept for the test.
  private final class FakePhoneLibrary: Sendable {
    let catalog = LockIsolated<[PhoneModelOffer]>([])
    let states = LockIsolated<[String: PhoneModelState]>([:])
    let usedBytes = LockIsolated<Int64>(0)
    let memory = LockIsolated(PhoneMemory(freeBytes: 0, totalBytes: 0))
    let apple = LockIsolated<AppleOnDeviceModel?>(nil)
    let link = LockIsolated<PhoneLink>(.wifi)
    let inUse = LockIsolated<String?>(nil)
    let loadFailure = LockIsolated<PhoneModelFailure?>(nil)
    let loadCalls = LockIsolated<[(String, Bool)]>([])
    let pauseCalls = LockIsolated<[String]>([])
    let resumeCalls = LockIsolated<[String]>([])
    let deleteCalls = LockIsolated<[String]>([])
    let useCalls = LockIsolated<[String?]>([])
    let searchResult = LockIsolated<Result<[PhoneModelSearchHit], PhoneSearchFailure>>(.success([]))
    let searchCalls = LockIsolated<[String]>([])
    let detailsResult = LockIsolated<Result<PhoneModelDetails, PhoneModelFailure>>(
      .success(PhoneModelDetails(repo: "", isGated: false, files: []))
    )
    let detailsCalls = LockIsolated<[String]>([])
    let keyCheckResult = LockIsolated<PhoneKeyCheck>(.noKey)
    let keyCheckCalls = LockIsolated(0)
    let terminations = LockIsolated(0)
    private let streams = LockIsolated<[AsyncStream<[String: PhoneModelState]>.Continuation]>([])

    func client() -> PhoneModelsClient {
      PhoneModelsClient(
        catalog: { self.catalog.value },
        states: { self.makeStates() },
        load: { card, allowMobile in
          self.loadCalls.withValue { $0.append((card.sha256, allowMobile)) }
          return self.loadFailure.value
        },
        pause: { id in self.pauseCalls.withValue { $0.append(id) } },
        resume: { id in self.resumeCalls.withValue { $0.append(id) } },
        delete: { id in self.deleteCalls.withValue { $0.append(id) } },
        usedBytes: { self.usedBytes.value },
        search: { query in
          self.searchCalls.withValue { $0.append(query) }
          return self.searchResult.value
        },
        details: { hit in
          self.detailsCalls.withValue { $0.append(hit.repo) }
          return self.detailsResult.value
        },
        phoneMemory: { self.memory.value },
        appleOnDevice: { self.apple.value },
        link: { self.link.value },
        keyCheck: {
          self.keyCheckCalls.withValue { $0 += 1 }
          return self.keyCheckResult.value
        },
        inUse: { self.inUse.value },
        use: { id in
          self.useCalls.withValue { $0.append(id) }
          self.inUse.setValue(id)
        }
      )
    }

    /// The first value is the state now, so a page opened again catches up.
    private func makeStates() -> AsyncStream<[String: PhoneModelState]> {
      AsyncStream { continuation in
        continuation.onTermination = { _ in
          self.terminations.withValue { $0 += 1 }
        }
        continuation.yield(states.value)
        streams.withValue { $0.append(continuation) }
      }
    }

    /// A change while the page is open, or closed: the newest stream hears it.
    func push(_ snapshot: [String: PhoneModelState]) {
      states.setValue(snapshot)
      streams.value.last?.yield(snapshot)
    }
  }

  private func makeStore(
    _ state: @autoclosure @escaping () -> PhoneModelsFeature.State = PhoneModelsFeature.State(),
    fake: FakePhoneLibrary,
    opened: LockIsolated<[URL]> = LockIsolated<[URL]>([])
  ) -> TestStoreOf<PhoneModelsFeature> {
    // The state opens the key's keychain when it is made, so it is made inside
    // the test's own in-memory keychain, never the phone's.
    withDependencies {
      $0.keychainStorage = .inMemory()
    } operation: {
      TestStore(initialState: state()) {
        PhoneModelsFeature()
      } withDependencies: {
        $0.phoneModels = fake.client()
        $0.keychainStorage = .inMemory()
        $0.openURL = OpenURLEffect { url in
          opened.withValue { $0.append(url) }
          return true
        }
      }
    }
  }

  // MARK: Opening the page

  @Test func openingThePageReadsEverythingAndFollowsTheStates() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    let memory = PhoneMemory(freeBytes: 41_000_000_000, totalBytes: 128_000_000_000)
    fake.catalog.setValue([qwen])
    fake.usedBytes.setValue(qwen.card.bytes)
    fake.memory.setValue(memory)
    fake.apple.setValue(AppleOnDeviceModel(name: "Apple Intelligence", isReady: true))
    fake.inUse.setValue(qwen.id)
    fake.states.setValue([qwen.id: .ready])

    let store = makeStore(fake: fake)
    await store.send(.task) {
      $0.isOpen = true
      $0.isReading = true
    }
    await store.receive(.read(
      catalog: [qwen], usedBytes: qwen.card.bytes, memory: memory,
      apple: AppleOnDeviceModel(name: "Apple Intelligence", isReady: true), link: .wifi, inUse: qwen.id
    )) {
      $0.isReading = false
      $0.catalog = [qwen]
      $0.usedBytes = qwen.card.bytes
      $0.memory = memory
      $0.apple = AppleOnDeviceModel(name: "Apple Intelligence", isReady: true)
      $0.link = .wifi
      $0.inUse = qwen.id
    }
    await store.receive(\.statesRead) {
      $0.states = [qwen.id: .ready]
      $0.usedBytes = qwen.card.bytes
    }
    #expect(store.state.onPhone.map(\.id) == [qwen.id])
    #expect(store.state.readyOffers.map(\.id) == [qwen.id])
    #expect(!store.state.isEmpty)
    #expect(store.state.readyNote == nil, "Opening the page on a ready model stays quiet")
    #expect(store.state.spaceUsed == PhoneBytes.text(qwen.card.bytes))

    await store.send(.disappeared) {
      $0.isOpen = false
      $0.isReading = false
    }
    await store.finish()
  }

  @Test func statesThatChangeWhileThePageIsClosedAreCaughtUpOnReopen() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    fake.catalog.setValue([qwen])
    fake.states.setValue([qwen.id: .loading(done: 1_200_000_000, of: qwen.card.bytes)])

    let store = makeStore(fake: fake)
    await store.send(.task) {
      $0.isOpen = true
      $0.isReading = true
    }
    await store.receive(.read(
      catalog: [qwen], usedBytes: 0, memory: PhoneMemory(freeBytes: 0, totalBytes: 0),
      apple: nil, link: .wifi, inUse: nil
    )) {
      $0.isReading = false
      $0.catalog = [qwen]
      $0.memory = PhoneMemory(freeBytes: 0, totalBytes: 0)
    }
    await store.receive(\.statesRead) {
      $0.states = [qwen.id: .loading(done: 1_200_000_000, of: qwen.card.bytes)]
      $0.usedBytes = 1_200_000_000
    }
    await store.send(.disappeared) {
      $0.isOpen = false
      $0.isReading = false
    }

    // Closing the page cancels its stream. The download then finishes while
    // the page is closed: the old stream hears nothing, and the next read
    // brings the state.
    #expect(await eventually { fake.terminations.value >= 1 }, "The closed page stopped listening")
    fake.push([qwen.id: .ready])

    await store.send(.task) { $0.isOpen = true }
    await store.receive(.read(
      catalog: [qwen], usedBytes: 0, memory: PhoneMemory(freeBytes: 0, totalBytes: 0),
      apple: nil, link: .wifi, inUse: nil
    )) {
      $0.usedBytes = 0
    }
    await store.receive(\.statesRead) {
      $0.states = [qwen.id: .ready]
      $0.usedBytes = qwen.card.bytes
      $0.readyNote = "Qwen3.5 4B is ready."
    }
    #expect(store.state.stateOf(qwen.id) == .ready)
    #expect(store.state.readyNote == "Qwen3.5 4B is ready.")

    await store.send(.disappeared) {
      $0.isOpen = false
      $0.isReading = false
    }
    await store.finish()
  }

  @Test func pullingToRefreshReadsAgain() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    let memory = PhoneMemory(freeBytes: 10_000_000_000, totalBytes: 128_000_000_000)
    fake.catalog.setValue([qwen])
    fake.memory.setValue(memory)

    let store = makeStore(fake: fake)
    await store.send(.refreshPulled) { $0.isReading = true }
    await store.receive(.read(
      catalog: [qwen], usedBytes: 0, memory: memory, apple: nil, link: .wifi, inUse: nil
    )) {
      $0.isReading = false
      $0.catalog = [qwen]
      $0.memory = memory
    }
  }

  // MARK: Downloads

  @Test func aDownloadStartsOnWiFiAndPauseAndResumeReachTheLibrary() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    let store = makeStore(state, fake: fake)

    await store.send(.loadTapped(qwen.id))
    await store.finish()
    #expect(fake.loadCalls.value.map { $0.0 } == [qwen.id])
    #expect(fake.loadCalls.value.map { $0.1 } == [false], "Wi-Fi needs no question")

    let loading = PhoneModelState.loading(done: 1_200_000_000, of: qwen.card.bytes)
    await store.send(.statesRead([qwen.id: loading])) {
      $0.states = [qwen.id: loading]
      $0.usedBytes = 1_200_000_000
    }
    await store.send(.pausedTapped(qwen.id))
    await store.finish()
    #expect(fake.pauseCalls.value == [qwen.id])

    let paused = PhoneModelState.paused(done: 1_200_000_000, of: qwen.card.bytes)
    await store.send(.statesRead([qwen.id: paused])) {
      $0.states = [qwen.id: paused]
      $0.usedBytes = 1_200_000_000
    }
    await store.send(.resumedTapped(qwen.id))
    await store.finish()
    #expect(fake.resumeCalls.value == [qwen.id])
  }

  @Test func aWrongHashIsThrownAwayAndCanBeTriedAgain() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    fake.loadFailure.setValue(.wrongFile)
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    let store = makeStore(state, fake: fake)

    await store.send(.loadTapped(qwen.id))
    await store.receive(.loadFailed(id: qwen.id, failure: .wrongFile)) {
      $0.states[qwen.id] = .failed(.wrongFile)
    }
    #expect(store.state.stateOf(qwen.id) == .failed(.wrongFile))
    #expect(PhoneModelFailure.wrongFile.words.contains("fingerprint"))
    #expect(PhoneModelFailure.wrongFile.words.contains("Try again"))
    #expect(PhoneModelFailure.wrongFile.actionTitle == "Try Again")

    await store.send(.loadTapped(qwen.id))
    await store.receive(.loadFailed(id: qwen.id, failure: .wrongFile)) {
      $0.states[qwen.id] = .failed(.wrongFile)
    }
    #expect(fake.loadCalls.value.count == 2, "Try Again asks the library again")
  }

  @Test func noSpaceSaysHowMuchIsNeededAndFree() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    let failure = PhoneModelFailure.noSpace(needed: 3_000_000_000, free: 1_000_000_000)
    fake.loadFailure.setValue(failure)
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    let store = makeStore(state, fake: fake)

    await store.send(.loadTapped(qwen.id))
    await store.receive(.loadFailed(id: qwen.id, failure: failure)) {
      $0.states[qwen.id] = .failed(failure)
    }
    #expect(store.state.stateOf(qwen.id) == .failed(failure))
    #expect(failure.words.contains("Free some space"))
    #expect(failure.actionTitle == "Try Again")
  }

  @Test func mobileDataAsksOnceWithTheSize() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    state.link = .mobile
    let store = makeStore(state, fake: fake)

    await store.send(.loadTapped(qwen.id)) {
      $0.askingMobile = qwen
    }
    #expect(fake.loadCalls.value.isEmpty, "Nothing starts before the person says yes")

    await store.send(.mobileDataAllowed(qwen.id)) {
      $0.askingMobile = nil
      $0.allowedMobile = [qwen.id]
    }
    await store.finish()
    #expect(fake.loadCalls.value.map { $0.1 } == [true])

    // The same visit does not ask again.
    await store.send(.loadTapped(qwen.id))
    await store.finish()
    #expect(fake.loadCalls.value.count == 2)
    #expect(store.state.askingMobile == nil)
  }

  @Test func mobileDataCanBeRefused() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    state.link = .mobile
    let store = makeStore(state, fake: fake)

    await store.send(.loadTapped(qwen.id)) {
      $0.askingMobile = qwen
    }
    await store.send(.mobileDataRefused) {
      $0.askingMobile = nil
    }
    #expect(fake.loadCalls.value.isEmpty)
  }

  // MARK: Delete

  @Test func deleteAsksOnceAndSaysHowMuchSpaceComesBack() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    state.states = [qwen.id: .ready]
    state.usedBytes = qwen.card.bytes
    state.memory = PhoneMemory(freeBytes: 1_000_000_000, totalBytes: 10_000_000_000)
    state.inUse = qwen.id
    let store = makeStore(state, fake: fake)

    await store.send(.deleteTapped(qwen.id)) {
      $0.confirmingDelete = qwen
    }
    await store.send(.deleteConfirmed(qwen.id)) {
      $0.confirmingDelete = nil
    }
    await store.receive(.freed(id: qwen.id, name: qwen.card.name, bytes: qwen.card.bytes)) {
      $0.freedNote = "Deleted Qwen3.5 4B. \(PhoneBytes.text(qwen.card.bytes)) is free again."
      $0.states[qwen.id] = .none
      $0.usedBytes = 0
      $0.memory = PhoneMemory(
        freeBytes: 1_000_000_000 + qwen.card.bytes,
        totalBytes: 10_000_000_000
      )
      $0.inUse = nil
    }
    await store.finish()
    #expect(fake.deleteCalls.value == [qwen.id])
    #expect(fake.useCalls.value == [nil], "The model in use is let go")
    #expect(store.state.stateOf(qwen.id) == .none)
    #expect(store.state.freedNote?.contains("free again") == true)
  }

  @Test func deleteCanBeCancelled() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    state.states = [qwen.id: .ready]
    let store = makeStore(state, fake: fake)

    await store.send(.deleteTapped(qwen.id)) {
      $0.confirmingDelete = qwen
    }
    await store.send(.deleteCancelled) {
      $0.confirmingDelete = nil
    }
    #expect(fake.deleteCalls.value.isEmpty)
  }

  @Test func aGoneFileLeavesTheList() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    state.states = [qwen.id: .failed(.gone)]
    let store = makeStore(state, fake: fake)

    await store.send(.removeTapped(qwen.id))
    await store.receive(\.removed) {
      $0.states[qwen.id] = .none
    }
    #expect(fake.deleteCalls.value == [qwen.id])
    #expect(store.state.stateOf(qwen.id) == .none)
  }

  // MARK: Search and the gated model

  @Test func searchShowsResultsAndTheFormCheckAndNoResultsStates() async {
    let fake = FakePhoneLibrary()
    let hit = PhoneModelSearchHit(
      hit: PhoneModelHit(repo: "unsloth/Qwen3.5-4B-GGUF", downloads: 41_200, isGated: false),
      verdict: .well, title: "Qwen3.5 4B"
    )
    fake.searchResult.setValue(.success([hit]))
    let store = makeStore(fake: fake)

    await store.send(.searchTextChanged("q")) { $0.searchText = "q" }
    #expect(store.state.searchHint == "Type at least two letters.")
    await store.send(.searchSubmitted)
    #expect(fake.searchCalls.value.isEmpty, "One letter is not a search")

    await store.send(.searchTextChanged("qwen")) { $0.searchText = "qwen" }
    await store.send(.searchSubmitted) {
      $0.isSearching = true
      $0.searchError = nil
      $0.searchResults = []
      $0.hasSearched = false
    }
    await store.receive(\.searchFinished) {
      $0.isSearching = false
      $0.hasSearched = true
      $0.searchResults = [hit]
      $0.searchError = nil
    }
    #expect(store.state.searchResults == [hit])
    #expect(fake.searchCalls.value == ["qwen"])

    fake.searchResult.setValue(.success([]))
    await store.send(.searchTextChanged("zz")) { $0.searchText = "zz" }
    await store.send(.searchSubmitted) {
      $0.isSearching = true
      $0.searchError = nil
      $0.searchResults = []
      $0.hasSearched = false
    }
    await store.receive(\.searchFinished) {
      $0.isSearching = false
      $0.hasSearched = true
      $0.searchResults = []
      $0.searchError = nil
    }
    #expect(store.state.hasSearched)
    #expect(store.state.searchResults.isEmpty)
  }

  @Test func aSearchRefusedForTheKeyShowsTheKeyField() async {
    let fake = FakePhoneLibrary()
    fake.searchResult.setValue(.failure(.wrongKey))
    let store = makeStore(fake: fake)

    await store.send(.searchTextChanged("qwen")) { $0.searchText = "qwen" }
    await store.send(.searchSubmitted) {
      $0.isSearching = true
      $0.searchError = nil
      $0.searchResults = []
      $0.hasSearched = false
    }
    await store.receive(\.searchFinished) {
      $0.isSearching = false
      $0.hasSearched = true
      $0.searchResults = []
      $0.searchError = PhoneSearchFailure.wrongKey.words
      $0.showsKeyField = true
    }
    #expect(store.state.showsKeyField)
    #expect(store.state.searchError == PhoneSearchFailure.wrongKey.words)
  }

  @Test func aGatedHitOpensItsFilesAndThePageForItsKey() async {
    let fake = FakePhoneLibrary()
    let hit = PhoneModelSearchHit(
      hit: PhoneModelHit(repo: "meta-llama/Llama-3.3-8B-GGUF", downloads: 8_900, isGated: true),
      verdict: .slowly, title: "Llama 3.3 8B"
    )
    let details = PhoneModelDetails(
      repo: hit.hit.repo, isGated: true,
      files: [PhoneModelFile(name: "Llama-3.3-8B-Q4_K_M.gguf", bytes: 4_900_000_000, shape: "Q4_K_M")],
      licence: "Llama", purpose: "Reads long notes and sums them up."
    )
    fake.detailsResult.setValue(.success(details))
    let opened = LockIsolated<[URL]>([])
    let store = makeStore(fake: fake, opened: opened)

    await store.send(.hitTapped(hit)) {
      $0.detailsFor = hit
      $0.details = nil
      $0.detailsError = nil
      $0.isLoadingDetails = true
    }
    await store.receive(\.detailsFinished) {
      $0.isLoadingDetails = false
      $0.details = details
      $0.detailsError = nil
    }
    #expect(store.state.details?.isGated == true)
    #expect(store.state.details?.files.first?.bytes == 4_900_000_000)
    #expect(fake.detailsCalls.value == [hit.hit.repo])

    await store.send(.openPageTapped(hit.hit.repo))
    await store.finish()
    #expect(opened.value == [URL(string: "https://huggingface.co/\(hit.hit.repo)")!])
  }

  @Test func closingTheFilesStopsTheRead() async {
    let hit = PhoneModelSearchHit(
      hit: PhoneModelHit(repo: "unsloth/Qwen3.5-4B-GGUF", downloads: 1, isGated: false)
    )
    let details = PhoneModelDetails(
      repo: hit.hit.repo, isGated: false,
      files: [PhoneModelFile(name: "Qwen3.5-4B-Q4_K_M.gguf", bytes: 2_700_000_000, shape: "Q4_K_M")]
    )
    var state = PhoneModelsFeature.State()
    state.detailsFor = hit
    state.details = details
    state.isLoadingDetails = true
    let store = makeStore(state, fake: FakePhoneLibrary())

    await store.send(.detailsDismissed) {
      $0.detailsFor = nil
      $0.details = nil
      $0.detailsError = nil
      $0.isLoadingDetails = false
    }
  }

  // MARK: Keys

  @Test func aWrongKeySaysSoAndTheFieldCanBeChanged() async {
    let fake = FakePhoneLibrary()
    fake.keyCheckResult.setValue(.wrongKey)
    let store = makeStore(fake: fake)

    await store.send(.keyEdited("  hf_test  ")) {
      $0.$huggingFaceKey.withLock { $0 = "hf_test" }
    }
    #expect(store.state.isKeySaved)
    await store.send(.keyCheckTapped) {
      $0.isCheckingKey = true
      $0.keyCheck = nil
    }
    await store.receive(\.keyCheckFinished) {
      $0.isCheckingKey = false
      $0.keyCheck = .wrongKey
    }
    #expect(store.state.keyCheck == .wrongKey)
    #expect(PhoneKeyCheck.wrongKey.words.contains("didn’t accept"))
    #expect(fake.keyCheckCalls.value == 1)

    await store.send(.keyEdited("")) {
      $0.$huggingFaceKey.withLock { $0 = nil }
      $0.keyCheck = nil
    }
    #expect(!store.state.isKeySaved)
  }

  @Test func theKeyFieldShowsAndHides() async {
    let store = makeStore(fake: FakePhoneLibrary())
    await store.send(.keyFieldToggled) { $0.showsKeyField = true }
    await store.send(.keyFieldToggled) { $0.showsKeyField = false }
  }

  // MARK: The ten states

  @Test func theEmptyAndSlowStatesComeFromTheCatalog() {
    let qwen = offer("Qwen3.5 4B", sha: "a", verdict: .well)
    let llama = offer("Llama 3.3 8B", sha: "b", bytes: 4_900_000_000, verdict: .slowly)
    let mistral = offer("Mistral Small 3 24B", sha: "c", bytes: 14_300_000_000, verdict: .no)
    var state = PhoneModelsFeature.State()
    #expect(state.isEmpty)
    state.catalog = [qwen, llama, mistral]
    #expect(state.offered(.well).map(\.id) == [qwen.id])
    #expect(state.offered(.slowly).map(\.id) == [llama.id])
    #expect(state.offered(.no).map(\.id) == [mistral.id])
    #expect(state.isEmpty, "A catalog alone is still nothing on the phone")

    state.apple = AppleOnDeviceModel(name: "Apple Intelligence", isReady: true)
    #expect(!state.isEmpty)
    state.states[qwen.id] = .ready
    #expect(state.onPhone.map(\.id) == [qwen.id])
    #expect(state.offered(.well).isEmpty)
    #expect(state.savedBytes(qwen.id) == qwen.card.bytes)
    #expect(state.bytesOnPhone(in: state.states) == qwen.card.bytes)
  }

  @Test func everyFailureSaysWhatHappenedAndWhatToDo() {
    let failures: [PhoneModelFailure] = [
      .noSpace(needed: 3_000_000_000, free: 1_000_000_000),
      .needsWiFi,
      .offline,
      .gated(repo: "meta-llama/Llama-3.3-8B-GGUF"),
      .gone,
      .wrongFile,
      .other("Couldn’t start this download. Try again."),
    ]
    for failure in failures {
      #expect(!failure.words.isEmpty)
      #expect(!failure.actionTitle.isEmpty)
      #expect(!failure.logName.isEmpty)
    }
    #expect(PhoneModelFailure.needsWiFi.action == .useMobileData)
    #expect(PhoneModelFailure.gone.action == .remove)
    #expect(PhoneModelFailure.gone.words.contains("Remove"))
    #expect(PhoneModelFailure.gated(repo: "a/b").action == .openPage(repo: "a/b"))
    #expect(PhoneModelFailure.gated(repo: "a/b").words.contains("account"))
    #expect(PhoneModelFailure.wrongFile.action == .tryAgain)
    #expect(PhoneModelFailure.noSpace(needed: 3, free: 1).action == .tryAgain)
    #expect(PhoneModelFailure.offline.action == .tryAgain)
  }

  @Test func sizesReadInPlainWords() {
    #expect(PhoneBytes.gigabytes(2_700_000_000).hasSuffix("GB"))
    #expect(PhoneBytes.progress(done: 1_200_000_000, of: 2_700_000_000).contains(" of "))
    #expect(PhoneBytes.progress(done: 1_200_000_000, of: 2_700_000_000).hasSuffix("GB"))
    #expect(PhoneBytes.text(2_700_000_000).contains("GB"))
  }

  @Test func noInternetStopsLoadsAndSearches() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    state.link = .offline
    let store = makeStore(state, fake: fake)

    await store.send(.loadTapped(qwen.id)) {
      $0.states[qwen.id] = .failed(.offline)
    }
    #expect(fake.loadCalls.value.isEmpty)
    #expect(PhoneModelFailure.offline.words.contains("isn’t on the internet"))

    await store.send(.searchTextChanged("qwen")) { $0.searchText = "qwen" }
    await store.send(.searchSubmitted) {
      $0.isSearching = false
      $0.hasSearched = true
      $0.searchResults = []
      $0.searchError = PhoneSearchFailure.offline.words
    }
    #expect(fake.searchCalls.value.isEmpty)
    #expect(PhoneSearchFailure.offline.words.contains("needs the internet"))
  }

  @Test func aSuccessNoteIsSaidOnceAndCanBeDismissed() async {
    var state = PhoneModelsFeature.State()
    state.readyNote = "Qwen3.5 4B is ready."
    state.freedNote = "Deleted Qwen3.5 4B."
    let store = makeStore(state, fake: FakePhoneLibrary())
    await store.send(.noteDismissed) {
      $0.readyNote = nil
      $0.freedNote = nil
    }
  }

  @Test func aReadyModelOrApplesOwnCanBeTheOneInUse() async {
    let fake = FakePhoneLibrary()
    let qwen = offer()
    var state = PhoneModelsFeature.State()
    state.catalog = [qwen]
    state.states = [qwen.id: .ready]
    state.apple = AppleOnDeviceModel(name: "Apple Intelligence", isReady: true)
    let store = makeStore(state, fake: fake)

    await store.send(.useTapped(qwen.id)) { $0.inUse = qwen.id }
    await store.finish()
    #expect(fake.useCalls.value == [qwen.id])

    await store.send(.useTapped(PhoneModelsFeature.appleID)) {
      $0.inUse = PhoneModelsFeature.appleID
    }
    await store.finish()
    #expect(fake.useCalls.value == [qwen.id, PhoneModelsFeature.appleID])
    #expect(fake.inUse.value == PhoneModelsFeature.appleID)
  }
}
