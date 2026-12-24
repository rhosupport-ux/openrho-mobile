import ComposableArchitecture
import CryptoKit
import Foundation
import PhoneLibrary
import Sharing
import Testing
@testable import OpenCode

/// The page's live client with a fake `PhoneLibrarySession`: the catalog, the
/// details and their verdicts, the found cards kept beside the models, the key's
/// one road, and the one failure the library does not record itself.
@MainActor
struct PhoneModelsLiveTests {
  // MARK: Fixtures

  private func makeFolder() -> URL {
    FileManager.default.temporaryDirectory
      .appending(component: "phone-models-live-\(UUID().uuidString)", directoryHint: .isDirectory)
  }

  private func payload(_ count: Int = 64) -> Data {
    Data((0..<count).map { UInt8($0) })
  }

  private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  /// What the website answers for one tiny GGUF file at one fixed version.
  private func arrange(
    _ fake: FakePhoneSession,
    payload: Data,
    file: String = "tiny-Q4_K_M.gguf",
    repo: String = "acme/Tiny-GGUF",
    gated: Bool = false,
    commit: String = "0123456789abcdef0123456789abcdef01234567"
  ) {
    fake.payload = payload
    let hash = sha256(payload)
    fake.searchBody = Data(#"[{"id":"\#(repo)","downloads":7,"gated":\#(gated)}]"#.utf8)
    fake.modelBody = Data(#"{"sha":"\#(commit)"}"#.utf8)
    fake.treeBody = Data(
      #"[{"type":"file","path":"\#(file)","size":\#(payload.count),"lfs":{"oid":"\#(hash)","size":\#(payload.count)}}]"#.utf8
    )
    fake.gated = gated
  }

  /// Search, details, then the card, exactly as the files sheet does.
  private func addTiny(
    _ live: PhoneModelsLiveLibrary
  ) async -> (hit: PhoneModelSearchHit, file: PhoneFoundFile, offer: PhoneModelOffer)? {
    let hit: PhoneModelSearchHit
    switch await live.search("tiny") {
    case let .success(hits):
      guard let first = hits.first else {
        Issue.record("The search came back empty.")
        return nil
      }
      hit = first
    case let .failure(failure):
      Issue.record("The search failed: \(failure)")
      return nil
    }
    let details: PhoneModelDetails
    switch await live.details(hit.hit) {
    case let .success(value):
      details = value
    case let .failure(failure):
      Issue.record("The files could not be read: \(failure)")
      return nil
    }
    guard let file = details.files.first else {
      Issue.record("The model came with no file.")
      return nil
    }
    switch await live.addFound(hit, file: file, commit: details.commit) {
    case let .success(offer):
      return (hit, file, offer)
    case let .failure(failure):
      Issue.record("The card could not be made: \(failure)")
      return nil
    }
  }

  /// The newest state of every card, kept by a listener, and the listener.
  private func listen(
    _ live: PhoneModelsLiveLibrary
  ) -> (LockIsolated<[String: PhoneModelState]>, Task<Void, Never>) {
    let states = LockIsolated<[String: PhoneModelState]>([:])
    let task = Task {
      for await snapshot in live.states() {
        states.setValue(snapshot)
      }
    }
    return (states, task)
  }

  // MARK: The catalog

  @Test func theCatalogIsTheEightInOrderWithALineEach() async {
    let folder = makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let live = PhoneModelsLiveLibrary(folder: folder, session: FakePhoneSession())

    let catalog = live.catalog()
    #expect(catalog.map(\.id) == PhoneModelCard.picked.map(\.id), "The eight stand in the library's order")
    #expect(catalog.allSatisfy { !$0.purpose.isEmpty }, "Every row says what it is good for")
    #expect(!catalog.contains { $0.isFound })
    #expect(PhoneModelsLiveLibrary.purposes.count == PhoneModelCard.picked.count)
  }

  @Test func aVoiceStandsBesideTheModelsAndAnswersNoChat() throws {
    let folder = makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let live = PhoneModelsLiveLibrary(folder: folder, session: FakePhoneSession(), voices: PhoneModelCard.voices)

    let voice = try #require(live.catalog().last)
    #expect(voice.isVoice)
    var page = PhoneModelsFeature.State()
    page.catalog = live.catalog()
    #expect(page.offeredVoices == [voice])
    #expect(!page.offered(.well).contains(voice), "It stands under Voices only")

    page.states = [voice.id: .ready]
    #expect(page.onPhone == [voice])
    #expect(page.readyOffers.isEmpty, "No chat starts with a voice")
  }

  // MARK: Search and details

  @Test func theDetailsGiveEachFileItsVerdictAndTheFixedVersion() async {
    let folder = makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fake = FakePhoneSession()
    let data = payload()
    arrange(fake, payload: data)
    let live = PhoneModelsLiveLibrary(folder: folder, session: fake)

    guard case let .success(hits) = await live.search("tiny"), let hit = hits.first else {
      Issue.record("The search came back empty.")
      return
    }
    #expect(hit.hit.repo == "acme/Tiny-GGUF")
    #expect(!hit.hit.isGated)
    #expect(hit.verdict == nil, "A hit has no size yet, so the page has not worked its verdict out")

    guard case let .success(details) = await live.details(hit.hit) else {
      Issue.record("The files could not be read.")
      return
    }
    #expect(details.commit == "0123456789abcdef0123456789abcdef01234567")
    #expect(details.commit != "main")
    #expect(details.files.map(\.name) == ["tiny-Q4_K_M.gguf"])
    #expect(details.files.first?.sha256 == sha256(data))
    #expect(details.files.first?.verdict == .well, "64 bytes fit any iPhone")
    #expect(details.filesInOrder == details.files)
  }

  // MARK: The found cards we keep

  @Test func aFoundFileIsKeptAndComesBackAfterAReopen() async {
    let folder = makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fake = FakePhoneSession()
    arrange(fake, payload: payload())
    let live = PhoneModelsLiveLibrary(folder: folder, session: fake)

    guard let added = await addTiny(live) else { return }
    #expect(live.catalog().contains(added.offer))
    #expect(live.catalog().last?.isFound == true)
    #expect(added.offer.card.country.isEmpty, "An unknown country is left empty, never guessed")
    #expect(added.offer.card.maker == "acme", "The maker is the repo's owner")
    #expect(added.offer.card.usesTools == false, "Connectors stay off for a found model")
    #expect(
      FileManager.default.fileExists(
        atPath: folder.appending(component: PhoneModelsLiveLibrary.foundFileName).path
      ),
      "The card is kept in a small file beside the models"
    )

    let reopened = PhoneModelsLiveLibrary(folder: folder, session: FakePhoneSession())
    #expect(reopened.catalog().contains(added.offer), "The found card comes back after a restart")
  }

  @Test func deletingAFoundFileTakesItsCardAway() async {
    let folder = makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fake = FakePhoneSession()
    arrange(fake, payload: payload())
    let live = PhoneModelsLiveLibrary(folder: folder, session: fake)

    guard let added = await addTiny(live) else { return }
    await live.delete(added.offer.id)
    #expect(!live.catalog().contains { $0.id == added.offer.id })

    let reopened = PhoneModelsLiveLibrary(folder: folder, session: FakePhoneSession())
    #expect(
      !reopened.catalog().contains { $0.id == added.offer.id },
      "The card goes with the file, and does not come back"
    )
  }

  // MARK: The states

  @Test func statesAskEveryCardFirstSoAReadyFoundModelShows() async {
    let folder = makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fake = FakePhoneSession()
    arrange(fake, payload: payload())
    let live = PhoneModelsLiveLibrary(folder: folder, session: fake)

    guard let added = await addTiny(live) else { return }
    _ = live.load(added.offer.card, allowsCellular: false)
    let (states, listener) = listen(live)
    defer { listener.cancel() }
    #expect(await eventually { states.value[added.offer.id] == .ready })

    // A fresh library knows no found card: `states()` alone would never name
    // it. Asking each card first brings its state back from the disk.
    let reopened = PhoneModelsLiveLibrary(folder: folder, session: fake)
    let (reopenedStates, reopenedListener) = listen(reopened)
    defer { reopenedListener.cancel() }
    #expect(await eventually { reopenedStates.value[added.offer.id] == .ready })
    #expect(reopenedStates.value.count >= PhoneModelCard.picked.count)
  }

  @Test func anotherAppsClaimReachesTheStatesStream() async {
    let folder = makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let fake = FakePhoneSession()
    arrange(fake, payload: payload())
    let live = PhoneModelsLiveLibrary(folder: folder, session: fake)

    guard let added = await addTiny(live) else { return }
    let part = folder.appending(
      component: added.offer.card.sha256 + ".part", directoryHint: .isDirectory
    )
    try? FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
    let note = #"{"who":"another-app","since":\#(Date().timeIntervalSince1970)}"#
    try? Data(note.utf8).write(to: part.appending(component: "loading.json"))

    let (states, listener) = listen(live)
    defer { listener.cancel() }
    _ = live.load(added.offer.card, allowsCellular: false)
    let expected = PhoneModelState.failed(.other(PhoneModelsLiveLibrary.claimRefusal))
    #expect(await eventually { states.value[added.offer.id] == expected })
    let libraryState = await live.library.state(added.offer.card)
    #expect(
      libraryState == .none,
      "The library recorded no state of its own; the client had to publish this one"
    )
  }

  // MARK: The key

  @Test func theKeyGoesOnlyToHuggingFaceAndOnlyForAGatedRepo() async throws {
    try await withDependencies {
      $0.keychainStorage = .inMemory()
    } operation: {
      @Shared(.huggingFaceAPIKey) var key: String?
      $key.withLock { $0 = "hf_test" }

      // A free model's download never carries the key.
      let freeFolder = makeFolder()
      defer { try? FileManager.default.removeItem(at: freeFolder) }
      let freeFake = FakePhoneSession()
      arrange(freeFake, payload: payload(), gated: false)
      let freeLive = PhoneModelsLiveLibrary(folder: freeFolder, session: freeFake)
      guard let free = await addTiny(freeLive) else { return }
      _ = freeLive.load(free.offer.card, allowsCellular: false)
      let (freeStates, freeListener) = listen(freeLive)
      defer { freeListener.cancel() }
      #expect(await eventually { freeStates.value[free.offer.id] == .ready })
      #expect(
        freeFake.calls.allSatisfy { $0.authorization == nil },
        "A free model's download carries no key"
      )

      // A gated model gets it on huggingface.co, and never at the file host.
      let gatedFolder = makeFolder()
      defer { try? FileManager.default.removeItem(at: gatedFolder) }
      let gatedFake = FakePhoneSession()
      arrange(gatedFake, payload: payload(), gated: true)
      let gatedLive = PhoneModelsLiveLibrary(folder: gatedFolder, session: gatedFake)
      guard let gated = await addTiny(gatedLive) else { return }
      #expect(gated.offer.card.repo == "acme/Tiny-GGUF")
      _ = gatedLive.load(gated.offer.card, allowsCellular: false)
      let (gatedStates, gatedListener) = listen(gatedLive)
      defer { gatedListener.cancel() }
      #expect(await eventually { gatedStates.value[gated.offer.id] == .ready })

      let website = gatedFake.calls.filter {
        $0.url.host == "huggingface.co" && $0.url.path.contains("/resolve/")
      }
      #expect(!website.isEmpty)
      #expect(website.allSatisfy { $0.authorization == "Bearer hf_test" })
      let fileHost = gatedFake.calls.filter { $0.url.host == "cdn.test" }
      #expect(!fileHost.isEmpty)
      #expect(fileHost.allSatisfy { $0.authorization == nil }, "The key never goes to the file host")
    }
  }

  @Test func theKeyCheckSaysWhatHuggingFaceAnswers() async throws {
    try await withDependencies {
      $0.keychainStorage = .inMemory()
    } operation: {
      @Shared(.huggingFaceAPIKey) var key: String?
      $key.withLock { $0 = nil }
      let folder = makeFolder()
      defer { try? FileManager.default.removeItem(at: folder) }
      let fake = FakePhoneSession()
      let live = PhoneModelsLiveLibrary(folder: folder, session: fake)
      #expect(await live.keyCheck() == .noKey)

      $key.withLock { $0 = "hf_test" }
      fake.whoamiStatus = 401
      #expect(await live.keyCheck() == .wrongKey)
      fake.whoamiStatus = 200
      #expect(await live.keyCheck() == .works)
      fake.offline = true
      #expect(await live.keyCheck() == .offline)
      #expect(
        fake.calls.contains {
          $0.url.path == "/api/whoami-v2" && $0.authorization == "Bearer hf_test"
        },
        "The check asks Hugging Face itself with the saved key"
      )
    }
  }

  // MARK: The app's background handover

  @Test func onlyOurTwoBackgroundSessionsAreHandled() {
    #expect(PhoneModelsClient.handlesBackgroundSession(PhoneLibraryLiveSession.wifiIdentifier))
    #expect(PhoneModelsClient.handlesBackgroundSession(PhoneLibraryLiveSession.anyIdentifier))
    #expect(!PhoneModelsClient.handlesBackgroundSession("com.example.other"))
  }
}

/// Answers like the website and its file host, and remembers every call: what
/// address, which key, and which bytes.
nonisolated final class FakePhoneSession: PhoneLibrarySession, @unchecked Sendable {
  nonisolated struct Call: Sendable {
    var url: URL
    var authorization: String?
    var range: String?
  }

  private let lock = NSLock()
  private var recorded: [Call] = []

  var payload = Data()
  var searchBody = Data("[]".utf8)
  var modelBody = Data(#"{"sha":"0123456789abcdef0123456789abcdef01234567"}"#.utf8)
  var treeBody = Data("[]".utf8)
  var whoamiStatus = 200
  var offline = false
  var cellular = false
  var gated = false

  var calls: [Call] {
    lock.lock()
    defer { lock.unlock() }
    return recorded
  }

  func perform(
    _ request: URLRequest,
    writeBodyTo destination: URL?,
    allowsCellular: Bool
  ) async throws -> PhoneHTTPResult {
    guard let url = request.url else { throw URLError(.badURL) }
    let call = Call(
      url: url,
      authorization: request.value(forHTTPHeaderField: "Authorization"),
      range: request.value(forHTTPHeaderField: "Range")
    )
    lock.withLock { recorded.append(call) }
    if offline { throw URLError(.notConnectedToInternet) }
    if cellular, !allowsCellular { throw URLError(.dataNotAllowed) }
    if url.host == "huggingface.co" {
      if url.path == "/api/whoami-v2" {
        return PhoneHTTPResult(status: whoamiStatus, headers: [:], body: Data(), url: url)
      }
      if url.path == "/api/models" {
        return PhoneHTTPResult(status: 200, headers: [:], body: searchBody, url: url)
      }
      if url.path.contains("/tree/") {
        return PhoneHTTPResult(status: 200, headers: [:], body: treeBody, url: url)
      }
      if url.path.hasPrefix("/api/models/") {
        return PhoneHTTPResult(status: 200, headers: [:], body: modelBody, url: url)
      }
      if url.path.contains("/resolve/") {
        if gated, request.value(forHTTPHeaderField: "Authorization") == nil {
          return PhoneHTTPResult(
            status: 401, headers: ["x-error-code": "GatedRepo"], body: Data(), url: url
          )
        }
        if let destination {
          return try servePiece(url: url, request: request, destination: destination)
        }
        return PhoneHTTPResult(
          status: 302,
          headers: ["location": "https://cdn.test\(url.path)?signed=1"],
          body: Data(),
          url: url
        )
      }
    }
    return try servePiece(url: url, request: request, destination: destination)
  }

  func cancelDownloads(in folder: URL) async {}

  func freeBytes(in folder: URL) async throws -> Int64 { 100 * 1024 * 1024 * 1024 }

  func isOffline() async -> Bool { offline }

  func isCellular() async -> Bool { cellular }

  private func servePiece(
    url: URL,
    request: URLRequest,
    destination: URL?
  ) throws -> PhoneHTTPResult {
    let range = Self.parseRange(request.value(forHTTPHeaderField: "Range"))
    let start = range?.lowerBound ?? 0
    guard start < payload.count else {
      return PhoneHTTPResult(status: 416, headers: [:], body: Data(), url: url)
    }
    let end = min(range?.upperBound ?? payload.count - 1, payload.count - 1)
    let piece = payload.subdata(in: start..<(end + 1))
    if let destination {
      try FileManager.default.createDirectory(
        at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
      )
      try piece.write(to: destination)
    }
    return PhoneHTTPResult(status: 206, headers: [:], body: Data(), url: url)
  }

  private static func parseRange(_ text: String?) -> ClosedRange<Int>? {
    guard let text, text.hasPrefix("bytes=") else { return nil }
    let body = text.dropFirst("bytes=".count)
    let parts = body.split(separator: "-", maxSplits: 1)
    guard parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]) else { return nil }
    return start...end
  }
}
