import ComposableArchitecture
import Foundation
import PhoneLibrary
import Sharing

/// Settings › Models on this iPhone: what answers on the phone itself, how far
/// each download is, what else would fit here, and a search of Hugging Face.
/// The files and the downloads belong to `PhoneLibrary`; this page asks
/// `PhoneModelsClient` and draws the answer.
@Reducer
struct PhoneModelsFeature {
  /// Apple's own model stands beside the downloads but is never fetched.
  static let appleID = "apple"

  @ObservableState
  struct State: Equatable {
    var catalog: [PhoneModelOffer] = []
    /// Each model's state as the library last reported it, by `PhoneModelCard.id`.
    var states: [String: PhoneModelState] = [:]
    var usedBytes: Int64 = 0
    var memory: PhoneSpace?
    var apple: AppleOnDeviceModel?
    var link: PhoneLink = .wifi
    var inUse: String?
    var isReading = false
    /// True from the page opening until it leaves: one read and one stream.
    var isOpen = false

    /// The model waiting on the person's one yes to mobile data.
    var askingMobile: PhoneModelOffer?
    /// The models the person said yes to on mobile data, for this visit.
    var allowedMobile: Set<String> = []
    /// The model the person asked to delete, before they confirm.
    var confirmingDelete: PhoneModelOffer?
    /// "Deleted Qwen3.5 4B. 2.7 GB is free again." A success, said once.
    var freedNote: String?
    /// "Qwen3.5 4B couldn’t be deleted." The model is still there.
    var deleteFailedNote: String?
    /// "Qwen3.5 4B is ready." A success, said once.
    var readyNote: String?

    var searchText = ""
    var searchResults: [PhoneModelSearchHit] = []
    var isSearching = false
    var searchError: String?
    var hasSearched = false

    var detailsFor: PhoneModelSearchHit?
    var details: PhoneModelDetails?
    var isLoadingDetails = false
    var detailsError: String?
    /// The found file whose card is being made, by `PhoneFoundFile.id`.
    var preparingFile: String?
    /// Why that file could not be made into a model, in plain words.
    var prepareError: String?

    /// The person's own Hugging Face key, for a model behind the maker's terms.
    /// Kept in the Keychain by the app's own helper, never on our server.
    @Shared(.huggingFaceAPIKey) var huggingFaceKey: String?
    var showsKeyField = false
    var keyCheck: PhoneKeyCheck?
    var isCheckingKey = false

    // MARK: What the page shows

    func offer(_ id: String) -> PhoneModelOffer? {
      catalog.first { $0.id == id }
    }

    func stateOf(_ id: String) -> PhoneModelState {
      states[id] ?? .none
    }

    /// Every model the person started on this iPhone: ready, downloading,
    /// paused, being checked, or failed.
    var onPhone: [PhoneModelOffer] {
      catalog.filter { stateOf($0.id) != .none }
    }

    var readyOffers: [PhoneModelOffer] {
      onPhone.filter { stateOf($0.id) == .ready && !$0.isVoice }
    }

    /// Nothing on the phone and no Apple model: the empty state.
    var isEmpty: Bool {
      onPhone.isEmpty && apple == nil
    }

    /// The catalog's offers for one verdict that nothing has started yet.
    func offered(_ verdict: PhoneModelVerdict) -> [PhoneModelOffer] {
      catalog.filter { $0.verdict == verdict && stateOf($0.id) == .none && !$0.isVoice }
    }

    /// The voices that nothing has started yet.
    var offeredVoices: [PhoneModelOffer] {
      catalog.filter { $0.isVoice && stateOf($0.id) == .none }
    }

    /// The bytes this model has on the iPhone now: all of it when ready or
    /// being checked, the part that arrived when loading or paused, none when
    /// it failed or never started.
    func savedBytes(_ id: String) -> Int64 {
      switch stateOf(id) {
      case .ready, .checking:
        offer(id)?.card.bytes ?? 0
      case let .loading(done, _), let .paused(done, _):
        done
      case .none, .failed:
        0
      }
    }

    /// Space used by the catalog's models in one snapshot. The client's own
    /// count is used on the first read; after that the states keep it true.
    func bytesOnPhone(in states: [String: PhoneModelState]) -> Int64 {
      catalog.reduce(0) { total, offer in
        switch states[offer.id] ?? .none {
        case .ready, .checking:
          return total + offer.card.bytes
        case let .loading(done, _), let .paused(done, _):
          return total + done
        case .none, .failed:
          return total
        }
      }
    }

    var query: String {
      searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The form check: one letter is not a search.
    var searchHint: String? {
      query.count == 1 ? "Type at least two letters." : nil
    }

    var isKeySaved: Bool {
      huggingFaceKey?.isEmpty == false
    }

    var spaceUsed: String {
      PhoneBytes.text(usedBytes)
    }
  }

  @CasePathable
  enum Action: Equatable {
    case task
    /// The page left the screen: stop reading and stop listening.
    case disappeared
    case refreshPulled
    case read(
      catalog: [PhoneModelOffer], usedBytes: Int64, memory: PhoneSpace,
      apple: AppleOnDeviceModel?, link: PhoneLink, inUse: String?
    )
    case statesRead([String: PhoneModelState])
    case noteDismissed

    case loadTapped(String)
    case mobileDataAllowed(String)
    case mobileDataRefused
    case loadFailed(id: String, PhoneModelFailure)
    case pausedTapped(String)
    case resumedTapped(String)
    case deleteTapped(String)
    case deleteConfirmed(String)
    case deleteCancelled
    case deleteFailed(name: String)
    case freed(id: String, name: String, bytes: Int64)
    case removeTapped(String)
    case removed(String)
    case useTapped(String)
    /// "Start a Chat", before there is a computer: what is ready answers when nothing was chosen.
    case chatTapped

    case searchTextChanged(String)
    case searchSubmitted
    case searchFinished(Result<[PhoneModelSearchHit], PhoneSearchFailure>)
    case hitTapped(PhoneModelSearchHit)
    case detailsFinished(Result<PhoneModelDetails, PhoneModelFailure>)
    case detailsDismissed
    /// A file row's Download: make the card, keep it, and start the same load
    /// as every other model.
    case fileTapped(PhoneFoundFile)
    case filePrepared(Result<PhoneModelOffer, PhoneModelFailure>)

    case keyFieldToggled
    case keyEdited(String)
    case keyCheckTapped
    case keyCheckFinished(PhoneKeyCheck)
    case openPageTapped(String)
  }

  nonisolated private enum CancelID: Hashable, Sendable {
    case states, refresh, search, details, found, key
    case load(String), delete(String)
  }

  @Dependency(\.phoneModels) private var client
  @Dependency(\.openURL) private var openURL

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        // One read and one stream for each visit. Opening the page again reads
        // again, so whatever changed while it was closed is caught up.
        guard !state.isOpen else { return .none }
        state.isOpen = true
        state.isReading = state.catalog.isEmpty
        return read(streaming: true)

      case .refreshPulled:
        state.isReading = true
        return read(streaming: false)

      case .disappeared:
        state.isOpen = false
        state.isReading = false
        state.askingMobile = nil
        state.confirmingDelete = nil
        state.isSearching = false
        state.isLoadingDetails = false
        state.isCheckingKey = false
        state.detailsFor = nil
        state.details = nil
        state.detailsError = nil
        state.preparingFile = nil
        state.prepareError = nil
        return .merge(
          .cancel(id: CancelID.states),
          .cancel(id: CancelID.refresh),
          .cancel(id: CancelID.search),
          .cancel(id: CancelID.details),
          .cancel(id: CancelID.found),
          .cancel(id: CancelID.key)
        )

      case let .read(catalog, usedBytes, memory, apple, link, inUse):
        state.isReading = false
        state.catalog = catalog
        state.usedBytes = usedBytes
        state.memory = memory
        state.apple = apple
        state.link = link
        state.inUse = inUse
        return .none

      case let .statesRead(snapshot):
        let before = state.states
        state.states = snapshot
        if !state.catalog.isEmpty {
          state.usedBytes = state.bytesOnPhone(in: snapshot)
        }
        // A model that just became ready is a success, said once. A state the
        // page has never seen is not a change: opening the page stays quiet.
        let becameReady = snapshot
          .filter { id, value in
            value == .ready && before[id] != nil && before[id] != .ready
          }
          .keys
          .sorted()
          .first
        if let becameReady, let offer = state.offer(becameReady) {
          state.readyNote = "\(offer.card.name) is ready."
        }
        // The first model is the one that answers, without another tap.
        guard let becameReady, state.offer(becameReady)?.isVoice != true, state.inUse == nil else { return .none }
        state.inUse = becameReady
        let client = client
        return .run { _ in await client.use(becameReady) }

      case .chatTapped:
        // Apple's own model never becomes ready before the page's eyes, so it is chosen here.
        guard state.inUse == nil, let first = state.readyOffers.first?.id ?? (state.apple?.isReady == true ? Self.appleID : nil) else { return .none }
        state.inUse = first
        let client = client
        return .run { _ in await client.use(first) }

      case .noteDismissed:
        state.readyNote = nil
        state.freedNote = nil
        state.deleteFailedNote = nil
        return .none

      case let .loadTapped(id):
        guard let offer = state.offer(id) else { return .none }
        return beginLoad(offer, state: &state)

      case let .mobileDataAllowed(id):
        state.askingMobile = nil
        guard let offer = state.offer(id) else { return .none }
        switch state.stateOf(id) {
        case .none, .failed:
          break
        case .loading, .paused, .checking, .ready:
          return .none
        }
        state.allowedMobile.insert(id)
        guard state.link != .offline else {
          state.states[id] = .failed(.offline)
          return .none
        }
        return start(offer, allowMobile: true)

      case .mobileDataRefused:
        state.askingMobile = nil
        return .none

      case let .loadFailed(id, failure):
        state.states[id] = .failed(failure)
        AppLog.app.notice("Phone models: download did not start id=\(id) failure=\(failure.logName)")
        return .none

      case let .pausedTapped(id):
        guard case .loading = state.stateOf(id) else { return .none }
        let client = client
        return .run { _ in await client.pause(id) }

      case let .resumedTapped(id):
        guard case .paused = state.stateOf(id) else { return .none }
        let client = client
        return .run { _ in await client.resume(id) }

      case let .deleteTapped(id):
        guard state.stateOf(id) != .none, let offer = state.offer(id) else { return .none }
        state.confirmingDelete = offer
        return .none

      case let .deleteConfirmed(id):
        state.confirmingDelete = nil
        guard let offer = state.offer(id) else { return .none }
        let client = client
        let name = offer.card.name
        let bytes = state.savedBytes(id)
        return .merge(
          .cancel(id: CancelID.load(id)),
          .run { send in
            guard await client.delete(id) else {
              await send(.deleteFailed(name: name))
              return
            }
            await send(.freed(id: id, name: name, bytes: bytes))
          }
          .cancellable(id: CancelID.delete(id))
        )

      case .deleteCancelled:
        state.confirmingDelete = nil
        return .none

      case let .deleteFailed(name):
        state.deleteFailedNote = "\(name) couldn’t be deleted. Try again."
        return .none

      case let .freed(id, name, bytes):
        state.deleteFailedNote = nil
        state.freedNote = bytes > 0
          ? "Deleted \(name). \(PhoneBytes.text(bytes)) is free again."
          : "Deleted \(name)."
        state.readyNote = nil
        state.states[id] = .none
        state.usedBytes = max(0, state.usedBytes - bytes)
        if let memory = state.memory {
          state.memory = PhoneSpace(freeBytes: memory.freeBytes + bytes, totalBytes: memory.totalBytes)
        }
        // A found model's card goes with its file. One of the eight keeps its
        // card, so it can be got again.
        if state.offer(id)?.isFound == true {
          state.catalog.removeAll { $0.id == id }
          state.states[id] = nil
        }
        let wasInUse = state.inUse == id
        if wasInUse { state.inUse = nil }
        guard wasInUse else { return .none }
        let client = client
        return .run { _ in await client.use(nil) }

      case let .removeTapped(id):
        guard case let .failed(failure) = state.stateOf(id), failure == .gone else { return .none }
        let client = client
        return .run { send in
          _ = await client.delete(id)
          await send(.removed(id))
        }
        .cancellable(id: CancelID.delete(id))

      case let .removed(id):
        state.states[id] = .none
        if state.inUse == id { state.inUse = nil }
        if state.offer(id)?.isFound == true {
          state.catalog.removeAll { $0.id == id }
          state.states[id] = nil
        }
        return .none

      case let .useTapped(id):
        if id == Self.appleID {
          guard state.apple?.isReady == true else { return .none }
        } else {
          guard state.stateOf(id) == .ready else { return .none }
        }
        state.inUse = id
        let client = client
        return .run { _ in await client.use(id) }

      case let .searchTextChanged(text):
        state.searchText = text
        state.isSearching = false
        guard state.query.count >= 2 else {
          state.searchResults = []
          state.hasSearched = false
          state.searchError = nil
          return .cancel(id: CancelID.search)
        }
        return .cancel(id: CancelID.search)

      case .searchSubmitted:
        let query = state.query
        guard query.count >= 2 else { return .none }
        guard state.link != .offline else {
          state.isSearching = false
          state.hasSearched = true
          state.searchResults = []
          state.searchError = PhoneSearchFailure.offline.words
          return .none
        }
        state.isSearching = true
        state.searchError = nil
        state.searchResults = []
        state.hasSearched = false
        let client = client
        return .run { send in
          let result = await client.search(query)
          await send(.searchFinished(result))
        }
        .cancellable(id: CancelID.search, cancelInFlight: true)

      case let .searchFinished(result):
        state.isSearching = false
        state.hasSearched = true
        switch result {
        case let .success(hits):
          state.searchResults = hits
          state.searchError = nil
        case let .failure(failure):
          state.searchResults = []
          state.searchError = failure.words
          if failure == .wrongKey { state.showsKeyField = true }
        }
        return .none

      case let .hitTapped(hit):
        state.detailsFor = hit
        state.details = nil
        state.detailsError = nil
        state.isLoadingDetails = true
        let client = client
        return .run { send in
          let result = await client.details(hit.hit)
          await send(.detailsFinished(result))
        }
        .cancellable(id: CancelID.details, cancelInFlight: true)

      case let .detailsFinished(result):
        state.isLoadingDetails = false
        switch result {
        case let .success(details):
          state.details = details
          state.detailsError = nil
        case let .failure(failure):
          state.details = nil
          state.detailsError = failure.pageWords
        }
        return .none

      case .detailsDismissed:
        state.detailsFor = nil
        state.details = nil
        state.detailsError = nil
        state.isLoadingDetails = false
        state.preparingFile = nil
        state.prepareError = nil
        return .merge(
          .cancel(id: CancelID.details),
          .cancel(id: CancelID.found)
        )

      case let .fileTapped(file):
        guard state.preparingFile == nil,
              file.verdict != .no,
              let hit = state.detailsFor,
              let details = state.details
        else { return .none }
        state.preparingFile = file.id
        state.prepareError = nil
        let client = client
        return .run { send in
          let result = await client.addFound(hit, file, details.commit)
          await send(.filePrepared(result))
        }
        .cancellable(id: CancelID.found, cancelInFlight: true)

      case let .filePrepared(result):
        state.preparingFile = nil
        switch result {
        case let .success(offer):
          state.prepareError = nil
          // The files sheet closes so the new row, and the same mobile data
          // question every model gets, are in view.
          state.detailsFor = nil
          state.details = nil
          state.detailsError = nil
          state.isLoadingDetails = false
          if !state.catalog.contains(where: { $0.id == offer.id }) {
            state.catalog.append(offer)
          }
          return beginLoad(offer, state: &state)
        case let .failure(failure):
          state.prepareError = failure.pageWords
          return .none
        }

      case .keyFieldToggled:
        state.showsKeyField.toggle()
        guard !state.showsKeyField else { return .none }
        state.keyCheck = nil
        state.isCheckingKey = false
        return .cancel(id: CancelID.key)

      case let .keyEdited(raw):
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = trimmed.isEmpty ? nil : trimmed
        guard state.huggingFaceKey != saved else { return .none }
        state.$huggingFaceKey.withLock { $0 = saved }
        state.keyCheck = nil
        state.isCheckingKey = false
        return .cancel(id: CancelID.key)

      case .keyCheckTapped:
        guard state.isKeySaved else { return .none }
        guard state.link != .offline else {
          state.isCheckingKey = false
          state.keyCheck = .offline
          return .none
        }
        state.isCheckingKey = true
        state.keyCheck = nil
        let client = client
        return .run { send in
          let check = await client.keyCheck()
          await send(.keyCheckFinished(check))
        }
        .cancellable(id: CancelID.key, cancelInFlight: true)

      case let .keyCheckFinished(check):
        state.isCheckingKey = false
        state.keyCheck = check
        return .none

      case let .openPageTapped(repo):
        guard let url = PhoneModelLink.page(for: repo) else { return .none }
        let openURL = openURL
        return .run { _ in await openURL(url) }
      }
    }
  }

  /// One read of everything the page needs, then (on the first visit) the
  /// states as they change. Both live in one effect so a test sees them in the
  /// same order every time.
  private func read(streaming: Bool) -> Effect<Action> {
    let client = client
    return .run { send in
      let catalog = await client.catalog()
      let usedBytes = await client.usedBytes()
      let memory = await client.phoneMemory()
      let apple = await client.appleOnDevice()
      let link = await client.link()
      let inUse = client.inUse()
      await send(.read(
        catalog: catalog, usedBytes: usedBytes, memory: memory, apple: apple, link: link, inUse: inUse
      ))
      guard streaming else { return }
      for await snapshot in client.states() {
        await send(.statesRead(snapshot))
      }
    }
    .cancellable(id: streaming ? CancelID.states : CancelID.refresh, cancelInFlight: !streaming)
  }

  /// The one way a model starts: no internet says so at once, mobile data asks
  /// once with the size, and Wi-Fi goes straight on.
  private func beginLoad(_ offer: PhoneModelOffer, state: inout State) -> Effect<Action> {
    switch state.stateOf(offer.id) {
    case .none, .failed:
      break
    case .loading, .paused, .checking, .ready:
      return .none
    }
    guard state.link != .offline else {
      state.states[offer.id] = .failed(.offline)
      return .none
    }
    if state.link == .mobile, !state.allowedMobile.contains(offer.id) {
      state.askingMobile = offer
      return .none
    }
    return start(offer, allowMobile: state.allowedMobile.contains(offer.id))
  }

  private func start(_ offer: PhoneModelOffer, allowMobile: Bool) -> Effect<Action> {
    let client = client
    let id = offer.id
    return .run { send in
      if let failure = await client.load(offer.card, allowMobile) {
        await send(.loadFailed(id: id, failure))
      }
    }
    .cancellable(id: CancelID.load(id), cancelInFlight: true)
  }
}
