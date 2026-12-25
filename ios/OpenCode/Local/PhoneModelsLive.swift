import Foundation
import FoundationModels
import PhoneLibrary
import Sharing
import Synchronization

/// The page's client, joined to `PhoneLibrary`: one library and one live
/// session for the app, the found models we keep, and the states as they change.
nonisolated extension PhoneModelsClient {
  static let liveValue = Self(
    catalog: { PhoneModelsLiveLibrary.shared.catalog() },
    states: { PhoneModelsLiveLibrary.shared.states() },
    load: { card, allowMobile in
      await ThisPhone.start()  // The iPhone joins the server list when this model is ready.
      return PhoneModelsLiveLibrary.shared.load(card, allowsCellular: allowMobile)
    },
    pause: { id in await PhoneModelsLiveLibrary.shared.pause(id) },
    resume: { id in
      await ThisPhone.start()
      await PhoneModelsLiveLibrary.shared.resume(id)
    },
    delete: { id in await PhoneModelsLiveLibrary.shared.delete(id) },
    usedBytes: { await PhoneModelsLiveLibrary.shared.usedBytes() },
    search: { words in await PhoneModelsLiveLibrary.shared.search(words) },
    details: { hit in await PhoneModelsLiveLibrary.shared.details(hit) },
    addFound: { hit, file, commit in
      await PhoneModelsLiveLibrary.shared.addFound(hit, file: file, commit: commit)
    },
    phoneMemory: { await PhoneModelsLiveLibrary.shared.space() },
    appleOnDevice: { PhoneModelsLiveLibrary.appleOnDevice() },
    link: { await PhoneModelsLiveLibrary.shared.link() },
    keyCheck: { await PhoneModelsLiveLibrary.shared.keyCheck() },
    inUse: { ThisPhone.inUse },
    use: { id in await ThisPhone.use(id) }
  )

  /// Whether this is one of the two background sessions `PhoneLibraryLiveSession`
  /// makes. The app hands iOS's events for these two to the live session, and
  /// nobody else's.
  static func handlesBackgroundSession(_ identifier: String) -> Bool {
    identifier == PhoneLibraryLiveSession.wifiIdentifier
      || identifier == PhoneLibraryLiveSession.anyIdentifier
  }

  /// Hands iOS's completion handler to the app's one live session, which calls
  /// it when the session has finished its events. It runs on the main thread.
  static func handleBackgroundEvents(completion: @escaping () -> Void) {
    PhoneModelsLiveLibrary.shared.handBackgroundEvents(completion)
  }
}

/// One model the person found on Hugging Face, kept beside the models. The library
/// knows a card once its download began; this keeps it from the tap on, with
/// whether the maker asks for a key and the line the page shows.
nonisolated private struct PhoneFoundModel: Codable, Equatable, Sendable {
  var card: PhoneModelCard
  var isGated: Bool
  var purpose: String
}

/// The app's one library, made on first use and kept for the life of the app:
/// only one live session may exist for each background identifier.
nonisolated final class PhoneModelsLiveLibrary: Sendable {
  let folder: URL
  let session: any PhoneLibrarySession
  let library: PhoneLibrary
  let finder: PhoneModelSearch
  /// The voices the page offers beside the models.
  let voices: [PhoneModelCard]

  private struct State {
    var found: [PhoneFoundModel]
    /// The repos Hugging Face says ask for an account and a key.
    var gated: Set<String> = []
    /// The library's last word, by card id.
    var states: [String: PhoneModelState] = [:]
    /// Failures the library throws without recording one, by card id.
    var overrides: [String: PhoneModelState] = [:]
    var watchers: [UUID: AsyncStream<[String: PhoneModelState]>.Continuation] = [:]
    var pumping = false
  }

  private let state: Mutex<State>

  init(
    folder: URL, session: any PhoneLibrarySession, library: PhoneLibrary? = nil, voices: [PhoneModelCard] = []
  ) {
    self.voices = voices
    self.folder = folder
    self.session = session
    self.library = library ?? PhoneLibrary(folder: folder, session: session)
    self.finder = PhoneModelSearch(session: session)
    let found = Self.readFound(at: folder)
    self.state = Mutex(
      State(
        found: found,
        gated: Set(found.filter { $0.isGated }.map { $0.card.repo })
      )
    )
  }

  /// The page and the chat share one library and one downloader, both `ThisPhone`'s.
  fileprivate static let shared = PhoneModelsLiveLibrary(
    folder: ThisPhone.models, session: ThisPhone.downloads, library: ThisPhone.library, voices: PhoneModelCard.voices
  )

  // MARK: - What the page shows

  func catalog() -> [PhoneModelOffer] {
    let memory = Self.phoneMemoryBytes()
    var offers = PhoneModelCard.picked.map { card in
      PhoneModelOffer(
        card: card,
        verdict: card.verdict(phoneMemory: memory),
        purpose: Self.purposes[card.id] ?? Self.foundPurpose
      )
    }
    var seen = Set(offers.map(\.id))
    for model in state.withLock({ $0.found }) where !seen.contains(model.card.id) {
      offers.append(offer(for: model.card, purpose: model.purpose))
      seen.insert(model.card.id)
    }
    offers += voices.filter { !seen.contains($0.id) }.map { card in
      PhoneModelOffer(card: card, verdict: .well, purpose: Self.voicePurpose)
    }
    return offers
  }

  /// The maker's licence asks for the speaker's name.
  static let voicePurpose = "Reads answers aloud in English. Spoken by Alba MacKenna, made by Kyutai."

  /// One plain line for each of the eight, true and modest, by card id. The
  /// names are read from `PhoneModelCard.picked` so the ids are never retyped.
  static let purposes: [String: String] = {
    let byName = [
      "Qwen3.5 4B": "Writes and checks code on the phone.",
      "Ministral 3 3B": "Answers questions and helps with code on the phone.",
      "Gemma 4 E2B": "Answers short questions and tidies your writing.",
      "Granite 4.2 3B": "Answers questions and sums up long notes.",
      "SmolLM3 3B": "Answers questions and tidies your writing.",
      "Phi-4 mini": "Answers questions and sums up long notes.",
      "Qwen3.5 2B": "Answers short questions on the phone.",
      "Qwen3.5 0.8B": "Answers short questions, quickly.",
    ]
    var byID: [String: String] = [:]
    for card in PhoneModelCard.picked {
      if let line = byName[card.name] { byID[card.id] = line }
    }
    return byID
  }()

  /// A found model's line: what we can say about it without pretending to know more.
  static let foundPurpose = "Answers questions on this iPhone."

  private static func phoneMemoryBytes() -> Int64 {
    Int64(ProcessInfo.processInfo.physicalMemory)
  }

  private func offer(for card: PhoneModelCard, purpose: String) -> PhoneModelOffer {
    PhoneModelOffer(
      card: card,
      verdict: card.verdict(phoneMemory: Self.phoneMemoryBytes()),
      purpose: purpose,
      isFound: !Self.isPicked(card)
    )
  }

  private static func isPicked(_ card: PhoneModelCard) -> Bool {
    PhoneModelCard.picked.contains { $0.sha256.lowercased() == card.sha256.lowercased() }
  }

  // MARK: - The states

  /// Every model's state as it changes, keyed by card id. The first value is
  /// the state now: each card is asked one by one, because after a restart the
  /// library knows none of the found cards and `states()` speaks only about
  /// cards it was told about.
  func states() -> AsyncStream<[String: PhoneModelState]> {
    AsyncStream { continuation in
      let id = UUID()
      let first = state.withLock { state -> [String: PhoneModelState]? in
        state.watchers[id] = continuation
        guard !state.states.isEmpty else { return nil }
        return state.states.merging(state.overrides) { _, value in value }
      }
      continuation.onTermination = { [weak self] _ in
        self?.dropWatcher(id)
      }
      if let first { continuation.yield(first) }
      startPump()
    }
  }

  private func dropWatcher(_ id: UUID) {
    state.withLock { $0.watchers[id] = nil }
  }

  private func startPump() {
    let begins = state.withLock { state -> Bool in
      guard !state.pumping else { return false }
      state.pumping = true
      return true
    }
    guard begins else { return }
    Task { await pump() }
  }

  private func pump() async {
    var snapshot: [String: PhoneModelState] = [:]
    for card in cards() {
      // `path` remembers the card with the library, so its own snapshots name it.
      _ = await library.path(card)
      snapshot[card.id] = await library.state(card)
    }
    publish(snapshot)
    for await updates in await library.states() {
      var next: [String: PhoneModelState] = [:]
      for update in updates { next[update.card.id] = update.state }
      publish(next)
    }
  }

  private func publish(_ incoming: [String: PhoneModelState]) {
    let (snapshot, watchers) = state.withLock {
      state -> ([String: PhoneModelState], [AsyncStream<[String: PhoneModelState]>.Continuation]) in
      for (id, value) in incoming where value != .none {
        state.overrides[id] = nil
      }
      var next = incoming
      for card in allCards(found: state.found) where next[card.id] == nil {
        if let known = state.states[card.id] { next[card.id] = known }
      }
      for (id, value) in state.overrides { next[id] = value }
      state.states = next
      return (next, Array(state.watchers.values))
    }
    for watcher in watchers { watcher.yield(snapshot) }
  }

  private func setOverride(_ value: PhoneModelState?, for id: String) {
    let (snapshot, watchers) = state.withLock {
      state -> ([String: PhoneModelState]?, [AsyncStream<[String: PhoneModelState]>.Continuation]) in
      state.overrides[id] = value
      guard !state.states.isEmpty else { return (nil, []) }
      return (state.states.merging(state.overrides) { _, value in value }, Array(state.watchers.values))
    }
    guard let snapshot else { return }
    for watcher in watchers { watcher.yield(snapshot) }
  }

  // MARK: - Getting and removing

  /// Starts the download in a task that outlives the page, and answers nil at
  /// once: the states say how it goes. The library records every failure as a
  /// state before it throws, except another app's claim, which is published here.
  func load(_ card: PhoneModelCard, allowsCellular: Bool) -> PhoneModelFailure? {
    setOverride(nil, for: card.id)
    let token = token(for: card)
    let library = self.library
    Task {
      do {
        try await library.load(card, allowsCellular: allowsCellular, token: token)
      } catch {
        self.recordLoadFailure(error, card: card)
      }
    }
    return nil
  }

  /// Goes on with what is on disk. A download waits for Wi-Fi; on mobile data
  /// the library records `.needsWiFi` and the row asks once.
  func resume(_ id: String) async {
    guard let card = card(id) else { return }
    setOverride(nil, for: id)
    let token = token(for: card)
    let library = self.library
    Task {
      do {
        try await library.resume(card, allowsCellular: false, token: token)
      } catch {
        self.recordLoadFailure(error, card: card)
      }
    }
  }

  func pause(_ id: String) async {
    guard let card = card(id) else { return }
    await library.pause(card)
  }

  func delete(_ id: String) async -> Bool {
    guard let card = card(id) else { return true }
    do { try await library.delete(card) } catch {
      AppLog.app.error("Phone models: delete failed id=\(id)")
      return false
    }
    setOverride(nil, for: id)
    removeFound(card)
    if ThisPhone.inUse == id { await ThisPhone.use(nil) }
    return true
  }

  func usedBytes() async -> Int64 {
    await library.usedBytes()
  }

  /// The one failure `PhoneLibrary` throws without recording it first: another
  /// app holds the claim on the file, and the library's own states never say so.
  static let claimRefusal = "Another app is getting this model."

  private func recordLoadFailure(_ error: any Error, card: PhoneModelCard) {
    guard let failure = error as? PhoneModelFailure, failure == .other(Self.claimRefusal) else { return }
    setOverride(.failed(failure), for: card.id)
  }

  private func token(for card: PhoneModelCard) -> String? {
    guard state.withLock({ $0.gated.contains(card.repo) }) else { return nil }
    @Shared(.huggingFaceAPIKey) var key: String?
    guard let key, !key.isEmpty else { return nil }
    return key
  }

  // MARK: - Hugging Face

  func search(_ words: String) async -> Result<[PhoneModelSearchHit], PhoneSearchFailure> {
    do {
      let hits = try await self.finder.search(words)
      for hit in hits where hit.isGated { rememberGated(hit.repo) }
      return .success(hits.map { PhoneModelSearchHit(hit: $0, verdict: nil, title: nil) })
    } catch let failure as PhoneModelFailure {
      return .failure(Self.searchFailure(failure))
    } catch {
      return .failure(.other("Couldn’t search Hugging Face. Try again."))
    }
  }

  func details(_ hit: PhoneModelHit) async -> Result<PhoneModelDetails, PhoneModelFailure> {
    do {
      let commit = try await self.finder.headCommit(repo: hit.repo)
      let files = try await self.finder.files(repo: hit.repo, commit: commit)
      let memory = Self.phoneMemoryBytes()
      let rows = files.map { file in
        PhoneFoundFile(
          name: file.file,
          bytes: file.bytes,
          sha256: file.sha256.lowercased(),
          verdict: PhoneModelFit.verdict(fileBytes: file.bytes, phoneMemory: memory)
        )
      }
      if hit.isGated { rememberGated(hit.repo) }
      return .success(
        PhoneModelDetails(repo: hit.repo, commit: commit, isGated: hit.isGated, files: rows)
      )
    } catch let failure as PhoneModelFailure {
      if case .gated(_) = failure { rememberGated(hit.repo) }
      return .failure(failure)
    } catch {
      return .failure(.other("Couldn’t show this model’s files. Try again."))
    }
  }

  /// Makes the tapped file into a card at the fixed version the files were
  /// listed at, keeps the card, and answers the offer the page starts.
  func addFound(
    _ hit: PhoneModelSearchHit,
    file: PhoneFoundFile,
    commit: String
  ) async -> Result<PhoneModelOffer, PhoneModelFailure> {
    let sha = file.sha256.lowercased()
    guard !sha.isEmpty else {
      return .failure(.other("The website gave this file no check value, so it cannot be checked."))
    }
    guard !commit.isEmpty, commit != "main" else {
      return .failure(.other("The website did not name a fixed version. Try again."))
    }
    if let existing = catalog().first(where: { $0.id == sha }) {
      return .success(existing)
    }
    if hit.hit.isGated { rememberGated(hit.hit.repo) }
    let card = self.finder.card(
      repo: hit.hit.repo,
      commit: commit,
      file: PhoneGGUFFile(file: file.name, bytes: file.bytes, sha256: sha),
      name: Self.name(forRepo: hit.hit.repo),
      maker: Self.maker(forRepo: hit.hit.repo),
      country: "",
      licence: ""
    )
    let model = PhoneFoundModel(card: card, isGated: hit.hit.isGated, purpose: Self.foundPurpose)
    keep(model)
    return .success(offer(for: card, purpose: model.purpose))
  }

  /// "unsloth/Qwen3.5-4B-GGUF" reads as "Qwen3.5-4B" on the page.
  static func name(forRepo repo: String) -> String {
    var name = repo.split(separator: "/").last.map(String.init) ?? repo
    for suffix in ["-GGUF", "-gguf"] where name.hasSuffix(suffix) {
      name.removeLast(suffix.count)
    }
    return name.isEmpty ? repo : name
  }

  /// The repo's owner, which is the only maker the website tells us.
  static func maker(forRepo repo: String) -> String {
    repo.split(separator: "/").first.map(String.init) ?? repo
  }

  private static func searchFailure(_ failure: PhoneModelFailure) -> PhoneSearchFailure {
    switch failure {
    case .offline:
      .offline
    case .gated:
      .other("Hugging Face wants an account that accepted the maker’s terms. Open the model’s page.")
    case let .other(message):
      .other(message)
    case .noSpace, .needsWiFi, .gone, .wrongFile:
      .other("Couldn’t search Hugging Face. Try again.")
    }
  }

  private func rememberGated(_ repo: String) {
    state.withLock { _ = $0.gated.insert(repo) }
  }

  // MARK: - The key

  func keyCheck() async -> PhoneKeyCheck {
    @Shared(.huggingFaceAPIKey) var key: String?
    guard let key, !key.isEmpty else { return .noKey }
    guard let url = URL(string: "https://huggingface.co/api/whoami-v2") else {
      return .other("Couldn’t check the key. Try again.")
    }
    if await session.isOffline() { return .offline }
    do {
      let result = try await session.perform(
        PhoneDownloadGuard.request(url: url, range: nil, secret: key),
        writeBodyTo: nil,
        allowsCellular: true
      )
      switch result.status {
      case 200:
        return .works
      case 401:
        return .wrongKey
      default:
        return .other("Hugging Face answered \(result.status). Try again later.")
      }
    } catch {
      guard let urlError = error as? URLError else {
        return .other("Couldn’t check the key. Try again.")
      }
      switch urlError.code {
      case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
        .dnsLookupFailed, .timedOut, .internationalRoamingOff:
        return .offline
      default:
        return .other("Couldn’t check the key. Try again.")
      }
    }
  }

  // MARK: - Space, link, Apple's model

  /// The disk the models live on, free and total, in bytes.
  func space() async -> PhoneSpace {
    let free = (try? await session.freeBytes(in: folder)) ?? 0
    var probe = folder
    let manager = FileManager.default
    while !manager.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
      probe = probe.deletingLastPathComponent()
    }
    let values = try? probe.resourceValues(forKeys: [.volumeTotalCapacityKey])
    return PhoneSpace(freeBytes: free, totalBytes: Int64(values?.volumeTotalCapacity ?? 0))
  }

  func link() async -> PhoneLink {
    if await session.isOffline() { return .offline }
    if await session.isCellular() { return .mobile }
    return .wifi
  }

  /// Apple's own model. Nil on an iPhone that cannot run it at all; not ready
  /// while it is switched off or still coming.
  static func appleOnDevice() -> AppleOnDeviceModel? {
    switch SystemLanguageModel.default.availability {
    case .available:
      return AppleOnDeviceModel(name: "Apple Intelligence", isReady: true)
    case let .unavailable(reason):
      if case .deviceNotEligible = reason { return nil }
      return AppleOnDeviceModel(name: "Apple Intelligence", isReady: false)
    }
  }

  // MARK: - The found cards we keep

  /// The small file beside the models that keeps the found cards.
  static let foundFileName = "found.json"

  private static func readFound(at folder: URL) -> [PhoneFoundModel] {
    let url = folder.appending(component: foundFileName)
    guard let data = try? Data(contentsOf: url),
          let models = try? JSONDecoder().decode([PhoneFoundModel].self, from: data)
    else { return [] }
    return models
  }

  private static func writeFound(_ models: [PhoneFoundModel], to folder: URL) {
    let url = folder.appending(component: foundFileName)
    // Nothing found any more: the file goes, so no bytes sit beside the models.
    guard !models.isEmpty else {
      try? FileManager.default.removeItem(at: url)
      return
    }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(models) else { return }
    try? data.write(to: url, options: .atomic)
  }

  private func keep(_ model: PhoneFoundModel) {
    let models = state.withLock { state -> [PhoneFoundModel] in
      state.found.removeAll { $0.card.sha256.lowercased() == model.card.sha256.lowercased() }
      state.found.append(model)
      return state.found
    }
    Self.writeFound(models, to: folder)
  }

  /// A found model's card goes with it; one of the eight keeps its card so it
  /// can be got again.
  private func removeFound(_ card: PhoneModelCard) {
    guard !Self.isPicked(card) else { return }
    let models = state.withLock { state -> [PhoneFoundModel] in
      state.found.removeAll { $0.card.sha256.lowercased() == card.sha256.lowercased() }
      return state.found
    }
    Self.writeFound(models, to: folder)
  }

  private func cards() -> [PhoneModelCard] {
    allCards(found: state.withLock { $0.found })
  }

  private func allCards(found: [PhoneFoundModel]) -> [PhoneModelCard] {
    var list = PhoneModelCard.picked + voices
    var seen = Set(list.map(\.id))
    for model in found where !seen.contains(model.card.id) {
      list.append(model.card)
      seen.insert(model.card.id)
    }
    return list
  }

  private func card(_ id: String) -> PhoneModelCard? {
    cards().first { $0.id == id }
  }

  // MARK: - Background events

  /// Hands the system's completion handler to the live session, which calls it
  /// when the session has finished its events. iOS asks for the main thread, so
  /// the handler hops there; the session's own queue is not it.
  func handBackgroundEvents(_ completion: @escaping () -> Void) {
    guard let live = session as? PhoneLibraryLiveSession else { return completion() }
    let box = BackgroundCompletion(completion)
    live.handleBackgroundEvents { box.call() }
  }
}

/// iOS's completion handler for a background session, called on the main thread.
nonisolated private final class BackgroundCompletion: @unchecked Sendable {
  private let handler: () -> Void

  init(_ handler: @escaping () -> Void) {
    self.handler = handler
  }

  func call() {
    DispatchQueue.main.async { self.handler() }
  }
}
