import CryptoKit
import Foundation
import PhoneLibrary
import XCTest

final class PhoneLibraryTests: XCTestCase {
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("phonelibrary-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    if let folder {
      try? FileManager.default.removeItem(at: folder)
    }
  }

  // MARK: - Helpers

  private func makeCard(payload: Data, name: String = "Test model") -> PhoneModelCard {
    let hash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    return PhoneModelCard(
      name: name,
      maker: "Test maker",
      country: "Test country",
      licence: "MIT",
      repo: "test/model-GGUF",
      commit: String(repeating: "a", count: 40),
      file: "model.gguf",
      bytes: Int64(payload.count),
      sha256: hash,
      usesTools: false
    )
  }

  private func makeLibrary(
    _ fake: FakeSession,
    pieceBytes: Int64 = 16,
    who: String? = nil
  ) -> PhoneLibrary {
    PhoneLibrary(folder: folder, session: fake, pieceBytes: pieceBytes, who: who)
  }

  private func waitUntil(
    timeout: TimeInterval = 5,
    _ condition: @escaping @Sendable () -> Bool
  ) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTFail("The test waited too long for something that did not happen.")
    throw CancellationError()
  }

  private func pieceNamesOnDisk(_ card: PhoneModelCard) -> Set<String> {
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    let names = (try? FileManager.default.contentsOfDirectory(atPath: part.path)) ?? []
    return Set(names.filter { $0.allSatisfy { $0.isNumber } })
  }

  private func savedFile(_ card: PhoneModelCard) throws -> Data {
    let model = folder.appendingPathComponent(card.sha256).appendingPathComponent("model.gguf")
    return try Data(contentsOf: model)
  }

  // MARK: - The whole job

  func testWholeLoad() async throws {
    let payload = Data((0..<100).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    let library = makeLibrary(fake)

    let pathBefore = await library.path(card)
    XCTAssertNil(pathBefore)

    try await library.load(card)

    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
    let path = await library.path(card)
    let expected = folder.appendingPathComponent(card.sha256).appendingPathComponent("model.gguf")
    XCTAssertEqual(path, expected)
    let saved = try savedFile(card)
    XCTAssertEqual(saved, payload)
    let aboutURL = folder.appendingPathComponent(card.sha256).appendingPathComponent("about.json")
    let aboutData = try Data(contentsOf: aboutURL)
    let about = try JSONSerialization.jsonObject(with: aboutData) as? [String: Any]
    XCTAssertEqual(about?["name"] as? String, card.name)
    XCTAssertEqual(about?["maker"] as? String, card.maker)
    XCTAssertEqual(about?["licence"] as? String, card.licence)
    let used = await library.usedBytes()
    XCTAssertGreaterThan(used, Int64(payload.count))
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))

    // A new start of the app knows it too, though it is none of the picked ones.
    let ready = await makeLibrary(fake).ready()
    XCTAssertEqual(ready, [card])
  }

  func testPauseAndResumeFetchesOnlyWhatIsMissing() async throws {
    let payload = Data((0..<96).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    fake.holdFromByte = 48
    fake.startHolding()
    let library = makeLibrary(fake)

    let load = Task { try await library.load(card) }
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    try await waitUntil {
      // All six were asked for at once; three came.
      let names = (try? FileManager.default.contentsOfDirectory(atPath: part.path)) ?? []
      return fake.heldCount == 3 && names.filter { $0.hasPrefix("0") }.count == 3
    }
    await library.pause(card)
    _ = try? await load.value

    let paused = await library.state(card)
    guard case .paused(let done, let of) = paused else {
      return XCTFail("Expected a pause, saw \(paused).")
    }
    XCTAssertEqual(of, card.bytes)
    XCTAssertEqual(done, 48)
    let kept = pieceNamesOnDisk(card)
    XCTAssertEqual(kept, ["00000", "00001", "00002"])

    let before = fake.calls.count
    try await library.resume(card)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)

    let later = fake.calls.dropFirst(before)
    XCTAssertEqual(later.count, 3)
    for call in later {
      guard let range = FakeSession.parseRange(call.range) else {
        return XCTFail("A file host call without a byte range.")
      }
      let name = String(format: "%05d", range.lowerBound / 16)
      XCTAssertFalse(kept.contains(name), "Piece \(name) was fetched again.")
    }
    let saved = try savedFile(card)
    XCTAssertEqual(saved, payload)
  }

  func testRestartInTheMiddle() async throws {
    let payload = Data((0..<96).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
    for index in 0..<3 {
      let start = index * 16
      let piece = payload.subdata(in: start..<(start + 16))
      try piece.write(to: part.appendingPathComponent(String(format: "%05d", index)))
    }
    // A note left by an app that died long ago. It must not stop this load.
    let oldNote = Data(#"{"who":"the-other-app","since":0}"#.utf8)
    try oldNote.write(to: part.appendingPathComponent("loading.json"))

    let fake = FakeSession()
    fake.payload = payload
    let library = makeLibrary(fake)
    try await library.load(card)

    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
    XCTAssertEqual(fake.calls.count, 3)
    for call in fake.calls {
      guard let range = FakeSession.parseRange(call.range) else { continue }
      XCTAssertGreaterThanOrEqual(range.lowerBound, 48, "A piece already on disk was fetched again.")
    }
    let saved = try savedFile(card)
    XCTAssertEqual(saved, payload)
  }

  func testWrongHashThrowsThePiecesAway() async throws {
    let payload = Data((0..<64).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    fake.corruptFirstByte = true
    let library = makeLibrary(fake)

    do {
      try await library.load(card)
      XCTFail("The load should have failed.")
    } catch let failure as PhoneModelFailure {
      XCTAssertEqual(failure, .wrongFile)
    }

    let state = await library.state(card)
    XCTAssertEqual(state, .failed(.wrongFile))
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
    let path = await library.path(card)
    XCTAssertNil(path)
  }

  func testNoSpace() async throws {
    let payload = Data((0..<64).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    fake.free = 1024
    let library = makeLibrary(fake)
    let needed = card.bytes + 500 * 1024 * 1024

    do {
      try await library.load(card)
      XCTFail("The load should have failed.")
    } catch let failure as PhoneModelFailure {
      guard case .noSpace(let wanted, let free) = failure else {
        return XCTFail("Expected a space failure, saw \(failure).")
      }
      XCTAssertEqual(wanted, needed)
      XCTAssertEqual(free, 1024)
    }

    let state = await library.state(card)
    XCTAssertEqual(state, .failed(.noSpace(needed: needed, free: 1024)))
  }

  func testGated() async throws {
    let payload = Data((0..<32).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    fake.gated = true
    let library = makeLibrary(fake)

    do {
      try await library.load(card)
      XCTFail("The load should have failed.")
    } catch let failure as PhoneModelFailure {
      XCTAssertEqual(failure, .gated(repo: card.repo))
    }
    let state = await library.state(card)
    XCTAssertEqual(state, .failed(.gated(repo: card.repo)))
  }

  func testSecretGoesOnlyToHuggingFace() async throws {
    let payload = Data((0..<64).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    let library = makeLibrary(fake)
    try await library.load(card, token: "hf_secret")

    let website = fake.calls.filter { $0.url.host == "huggingface.co" }
    let fileHost = fake.calls.filter { $0.url.host == "cdn.test" }
    XCTAssertFalse(website.isEmpty)
    XCTAssertFalse(fileHost.isEmpty)
    for call in website {
      XCTAssertEqual(call.authorization, "Bearer hf_secret")
    }
    for call in fileHost {
      XCTAssertNil(call.authorization, "The secret went to the file host.")
    }
  }

  func testDeleteFreesTheSpace() async throws {
    let payload = Data((0..<64).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    let library = makeLibrary(fake)
    try await library.load(card)

    let before = await library.usedBytes()
    XCTAssertGreaterThan(before, 0)
    try await library.delete(card)
    let after = await library.usedBytes()
    XCTAssertEqual(after, 0)
    let state = await library.state(card)
    XCTAssertEqual(state, .none)
    let path = await library.path(card)
    XCTAssertNil(path)
  }

  func testTwoAppsDoNotLoadTheSameFileAtOnce() async throws {
    let payload = Data((0..<64).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    fake.holdFromByte = 0
    fake.startHolding()
    let first = makeLibrary(fake, who: "app-a")
    let second = makeLibrary(fake, who: "app-b")

    let load = Task { try await first.load(card) }
    try await waitUntil { fake.heldCount > 0 }

    do {
      try await second.load(card)
      XCTFail("The second app should have been refused.")
    } catch let failure as PhoneModelFailure {
      XCTAssertEqual(failure, .other("Another app is getting this model."))
    }
    let secondState = await second.state(card)
    XCTAssertEqual(secondState, .none)

    fake.releaseAll()
    try await load.value
    let firstState = await first.state(card)
    XCTAssertEqual(firstState, .ready)
  }

  /// An app that was ended in the middle leaves its own fresh note behind. It must not lock itself out.
  func testOwnNoteDoesNotStopTheSameApp() async throws {
    let payload = Data((0..<64).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
    let note = #"{"who":"\#(Bundle.main.bundleIdentifier ?? "phone-library")","since":\#(Date().timeIntervalSince1970)}"#
    try Data(note.utf8).write(to: part.appendingPathComponent("loading.json"))
    let fake = FakeSession()
    fake.payload = payload
    let library = makeLibrary(fake)
    try await library.load(card)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
  }

  /// Ended while the pieces were being joined: two and a half pieces stand in the file, the rest beside it.
  func testEndedWhileJoiningFetchesNothingAgain() async throws {
    let payload = Data((0..<90).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
    try payload.subdata(in: 0..<40).write(to: part.appendingPathComponent("model.gguf"))
    for index in 2..<6 {
      try payload.subdata(in: (index * 16)..<min(90, index * 16 + 16))
        .write(to: part.appendingPathComponent(String(format: "%05d", index)))
    }
    let fake = FakeSession()
    fake.payload = payload
    let library = makeLibrary(fake)
    let before = await library.state(card)
    XCTAssertEqual(before, .paused(done: 90, of: 90))
    try await library.load(card)
    XCTAssertTrue(fake.calls.isEmpty)
    XCTAssertEqual(try savedFile(card), payload)
  }

  func testWhatIsAlreadyHereNeedsNoRoomAgain() async throws {
    let payload = Data((0..<64).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
    try payload.subdata(in: 0..<16).write(to: part.appendingPathComponent("00000"))
    let fake = FakeSession()
    fake.payload = payload
    fake.free = PhoneLibrary.spareBytes + 48
    let library = makeLibrary(fake)
    try await library.load(card)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
  }

  /// The real website and the real downloader, one small piece of the smallest model. Only where asked for.
  func testRealWebsiteGivesTheAskedPiece() async throws {
    guard ProcessInfo.processInfo.environment["PHONE_LIBRARY_LIVE"] != nil else { throw XCTSkip("no network asked for") }
    let card = try XCTUnwrap(PhoneModelCard.picked.last)
    let part = folder.appendingPathComponent(card.sha256 + ".part")
    try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
    let session = PhoneLibraryLiveSession(folder: folder)
    defer { session.shutdown() }
    let url = try XCTUnwrap(URL(string: "https://huggingface.co/\(card.repo)/resolve/\(card.commit)/\(card.file)"))
    let destination = part.appendingPathComponent("00000")
    let result = try await session.perform(
      PhoneDownloadGuard.request(url: url, range: "bytes=0-1048575", secret: nil),
      writeBodyTo: destination, allowsCellular: true)
    XCTAssertEqual(result.status, 206)
    let data = try Data(contentsOf: destination)
    XCTAssertEqual(data.count, 1_048_576)
    XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "GGUF")
    let hits = try await PhoneModelSearch(session: session).search("qwen & friends")
    XCTAssertNotNil(hits)
  }

  // MARK: - The verdict

  func testVerdictAtFourSixEightTwelveGigabytes() {
    let memories: [Int64] = [4, 6, 8, 12].map { Int64($0) * 1024 * 1024 * 1024 }
    let expected: [String: [PhoneModelVerdict]] = [
      "Qwen3.5 4B": [.no, .no, .slowly, .well],
      "Ministral 3 3B": [.no, .slowly, .well, .well],
      "Gemma 4 E2B": [.no, .no, .slowly, .well],
      "Granite 4.2 3B": [.no, .slowly, .well, .well],
      "SmolLM3 3B": [.no, .slowly, .well, .well],
      "Phi-4 mini": [.no, .slowly, .well, .well],
      "Qwen3.5 2B": [.slowly, .well, .well, .well],
      "Qwen3.5 0.8B": [.well, .well, .well, .well],
    ]
    let needs: [String: Int64] = [
      "Qwen3.5 4B": 3_886_081_771,
      "Ministral 3 3B": 3_203_079_659,
      "Gemma 4 E2B": 4_306_752_212,
      "Granite 4.2 3B": 3_314_616_484,
      "SmolLM3 3B": 2_936_604_308,
      "Phi-4 mini": 3_599_658_612,
      "Qwen3.5 2B": 2_206_964_416,
      "Qwen3.5 0.8B": 1_346_397_888,
    ]

    XCTAssertEqual(PhoneModelCard.picked.count, 8)
    XCTAssertEqual(
      PhoneModelCard.picked.map(\.name),
      ["Qwen3.5 4B", "Ministral 3 3B", "Gemma 4 E2B", "Granite 4.2 3B", "SmolLM3 3B", "Phi-4 mini", "Qwen3.5 2B", "Qwen3.5 0.8B"]
    )
    for card in PhoneModelCard.picked {
      guard let wanted = expected[card.name] else {
        return XCTFail("No expected verdict for \(card.name).")
      }
      for (index, memory) in memories.enumerated() {
        XCTAssertEqual(card.verdict(phoneMemory: memory), wanted[index], "\(card.name) at \(memory) bytes of memory.")
      }
      XCTAssertEqual(PhoneModelFit.needs(fileBytes: card.bytes), needs[card.name] ?? -1, "\(card.name) needs.")
    }
  }

  // MARK: - Refusals

  func testOffline() async throws {
    let payload = Data((0..<32).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    fake.offline = true
    let library = makeLibrary(fake)

    do {
      try await library.load(card)
      XCTFail("The load should have failed.")
    } catch let failure as PhoneModelFailure {
      XCTAssertEqual(failure, .offline)
    }
    let state = await library.state(card)
    XCTAssertEqual(state, .failed(.offline))
  }

  func testNeedsWiFi() async throws {
    let payload = Data((0..<32).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    fake.cellular = true
    let library = makeLibrary(fake)

    do {
      try await library.load(card)
      XCTFail("The load should have failed.")
    } catch let failure as PhoneModelFailure {
      XCTAssertEqual(failure, .needsWiFi)
    }
    let state = await library.state(card)
    XCTAssertEqual(state, .failed(.needsWiFi))
  }

  func testCellularAllowedWhenAsked() async throws {
    let payload = Data((0..<32).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    fake.cellular = true
    let library = makeLibrary(fake)
    try await library.load(card, allowsCellular: true)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
  }

  // MARK: - Watching

  func testStatesStreamShowsProgress() async throws {
    let payload = Data((0..<32).map { UInt8($0) })
    let card = makeCard(payload: payload)
    let fake = FakeSession()
    fake.payload = payload
    let library = makeLibrary(fake)
    let stream = await library.states()
    var iterator = stream.makeAsyncIterator()
    let first = await iterator.next()
    XCTAssertEqual(first?.count, PhoneModelCard.picked.count)
    let allNone = first?.allSatisfy { $0.state == .none } ?? false
    XCTAssertTrue(allNone)

    try await library.load(card)
    let afterLoad = await library.state(card)
    XCTAssertEqual(afterLoad, .ready)
    var sawReady = false
    while let next = await iterator.next() {
      if next.contains(where: { $0.card == card && $0.state == .ready }) {
        sawReady = true
        break
      }
    }
    XCTAssertTrue(sawReady)
  }

  // MARK: - Search

  func testSearchHidesBannedMakers() async throws {
    let json = #"""
    [{"id":"unsloth/Qwen3.5-4B-GGUF","downloads":10,"gated":false},
     {"id":"meta/Llama-3.2-1B-GGUF","downloads":9,"gated":"manual"},
     {"id":"ai-forever/foo-GGUF","downloads":5,"gated":false},
     {"id":"sberbank-ai/bar-GGUF","downloads":3},
     {"id":"someone/gigachat-thing-GGUF","downloads":2},
     {"id":"acme/kandinsky-art-GGUF","downloads":1}]
    """#
    let fake = FakeSession()
    fake.apiBody = Data(json.utf8)
    let search = PhoneModelSearch(session: fake)
    let hits = try await search.search("qwen")
    XCTAssertEqual(hits.map(\.repo), ["unsloth/Qwen3.5-4B-GGUF", "meta/Llama-3.2-1B-GGUF"])
    XCTAssertEqual(hits.first?.downloads, 10)
    XCTAssertEqual(hits.first?.isGated, false)
    XCTAssertEqual(hits.last?.isGated, true)
  }

  func testFilesDropSplitPicturesAndBigFiles() async throws {
    let json = #"""
    [{"type":"file","path":"model-Q4_K_M.gguf","size":100,"lfs":{"oid":"AA11","size":100}},
     {"type":"file","path":"model-Q4_K_M-00001-of-00002.gguf","size":50,"lfs":{"oid":"BB22","size":50}},
     {"type":"file","path":"mmproj-model.gguf","size":10,"lfs":{"oid":"CC33","size":10}},
     {"type":"file","path":"huge.gguf","size":9000000000,"lfs":{"oid":"DD44","size":9000000000}},
     {"type":"file","path":"README.md","size":1},
     {"type":"file","path":"nohash.gguf","size":5}]
    """#
    let fake = FakeSession()
    fake.apiBody = Data(json.utf8)
    let search = PhoneModelSearch(session: fake)
    let files = try await search.files(repo: "acme/model-GGUF", commit: "abc123")
    XCTAssertEqual(files.map(\.file), ["model-Q4_K_M.gguf"])
    XCTAssertEqual(files.first?.bytes, 100)
    XCTAssertEqual(files.first?.sha256, "aa11")

    guard let file = files.first else {
      return XCTFail("No file came back.")
    }
    let card = search.card(
      repo: "acme/model-GGUF",
      commit: "abc123",
      file: file,
      name: "Found model",
      maker: "Acme",
      country: "United States",
      licence: "Apache-2.0"
    )
    XCTAssertEqual(card.sha256, "aa11")
    XCTAssertEqual(card.commit, "abc123")
    XCTAssertFalse(card.usesTools)
  }
}
