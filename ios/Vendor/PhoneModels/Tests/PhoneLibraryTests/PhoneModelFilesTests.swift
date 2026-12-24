import CryptoKit
import Foundation
import PhoneLibrary
import XCTest

/// A voice model is not one file: the hearing model is four, the speaking model seven, and every voice brings one
/// small sound of its own. These tests fetch such a model as one card.
final class PhoneModelFilesTests: XCTestCase {
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("phonelibrary-files-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    if let folder {
      try? FileManager.default.removeItem(at: folder)
    }
  }

  // MARK: - Helpers

  private struct Part {
    var path: String
    var payload: Data
    var repo: String?
    var commit: String?
    var from: String?
  }

  private static let commit = String(repeating: "a", count: 40)

  private static func hash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  /// A file of 32 bytes, cut from a run of bytes that differs per file.
  private func part(_ path: String, _ start: Int, repo: String? = nil, commit: String? = nil) -> Part {
    Part(path: path, payload: Data((start..<(start + 32)).map { UInt8($0) }), repo: repo, commit: commit)
  }

  private func threeParts() -> [Part] {
    [
      part("speech.gguf", 0),
      part("voices/en.onnx", 32),
      part("hearing/model.bin", 64),
    ]
  }

  private func file(_ part: Part) -> PhoneModelFile {
    PhoneModelFile(
      path: part.path,
      bytes: Int64(part.payload.count),
      sha256: Self.hash(part.payload),
      repo: part.repo,
      commit: part.commit,
      from: part.from
    )
  }

  private func makeCard(_ parts: [Part], name: String = "Voice model") -> PhoneModelCard {
    let files = parts.map(file)
    return PhoneModelCard(
      name: name,
      maker: "Test maker",
      country: "Test country",
      licence: "MIT",
      repo: "test/voice-kit",
      commit: Self.commit,
      file: "",
      bytes: files.reduce(Int64(0)) { $0 + $1.bytes },
      sha256: PhoneModelCard.sha256(of: files),
      usesTools: false,
      files: files
    )
  }

  private func fake(for parts: [Part]) -> FakeSession {
    let fake = FakeSession()
    fake.payloads = Dictionary(parts.map { ($0.path, $0.payload) }, uniquingKeysWith: { first, _ in first })
    return fake
  }

  private func makeLibrary(_ fake: FakeSession) -> PhoneLibrary {
    PhoneLibrary(folder: folder, session: fake, pieceBytes: 16, who: "test-app")
  }

  private func partFolder(_ card: PhoneModelCard) -> URL {
    folder.appendingPathComponent(card.sha256 + ".part", isDirectory: true)
  }

  private func readyFolder(_ card: PhoneModelCard) -> URL {
    folder.appendingPathComponent(card.sha256, isDirectory: true)
  }

  /// Pieces of one file of the set that are on disk, by name.
  private func pieceNames(_ card: PhoneModelCard, file index: Int) -> Set<String> {
    let sub = partFolder(card).appendingPathComponent(String(format: ".f%05d", index), isDirectory: true)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: sub.path)) ?? []
    return Set(names.filter { $0.allSatisfy { $0.isNumber } })
  }

  private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  private func waitUntil(
    timeout: TimeInterval = 10,
    _ condition: @escaping @Sendable () async -> Bool
  ) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if await condition() {
        return
      }
      try await Task.sleep(for: .milliseconds(2))
    }
    XCTFail("The test waited too long for something that did not happen.")
    throw CancellationError()
  }

  private func canonical(_ data: Data) throws -> String {
    let object = try JSONSerialization.jsonObject(with: data)
    let sorted = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return String(decoding: sorted, as: UTF8.self)
  }

  // MARK: - The whole job

  func testThreeFilesArriveWhole() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
    let library = makeLibrary(fake)

    let pathBefore = await library.path(card)
    let folderBefore = await library.folder(card)
    XCTAssertNil(pathBefore)
    XCTAssertNil(folderBefore)

    try await library.load(card)

    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
    let folderAnswer = await library.folder(card)
    let ready = try XCTUnwrap(folderAnswer)
    XCTAssertEqual(ready, readyFolder(card))
    for part in parts {
      let saved = try Data(contentsOf: ready.appendingPathComponent(part.path))
      XCTAssertEqual(saved, part.payload, part.path)
    }
    let pathAfter = await library.path(card)
    XCTAssertNil(pathAfter, "path is for a model of one file only.")
    XCTAssertFalse(exists(partFolder(card)), "The part folder is gone after the move.")

    let aboutData = try Data(contentsOf: ready.appendingPathComponent("about.json"))
    let about = try JSONDecoder().decode(PhoneModelCard.self, from: aboutData)
    XCTAssertEqual(about, card)
    let names = try FileManager.default.contentsOfDirectory(atPath: ready.path)
    XCTAssertEqual(Set(names), ["about.json", "speech.gguf", "voices", "hearing"])

    // A new start of the app sees the same thing from disk.
    let fresh = PhoneLibrary(folder: folder, session: fake, pieceBytes: 16)
    let freshState = await fresh.state(card)
    XCTAssertEqual(freshState, .ready)
    let freshFolder = await fresh.folder(card)
    XCTAssertEqual(freshFolder, readyFolder(card))
    // The card comes back from its about.json alone, so a model the page did not know about is listed too.
    let freshReady = await fresh.ready()
    XCTAssertEqual(freshReady, [card])
    // A voice of several files answers no chat, so no chat offers it.
    let chatModels = await fresh.chatModels()
    XCTAssertEqual(chatModels, [])
  }

  /// The progress of the whole card is one sum, and every missing piece of every file is handed to the session in
  /// one go, so iOS keeps going with all of it while the app sleeps.
  func testProgressIsOneSumAndAllPiecesGoTogether() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
    fake.holdPaths = ["voices/en.onnx", "hearing/model.bin"]
    fake.startHolding()
    let library = makeLibrary(fake)

    let load = Task { try await library.load(card) }
    try await waitUntil { fake.heldCount == 4 }
    try await waitUntil { await library.state(card) == .loading(done: 32, of: 96) }

    fake.releaseAll()
    try await load.value
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
  }

  func testPauseAndResumeFetchesOnlyWhatIsMissing() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
    fake.holdPaths = ["voices/en.onnx"]
    fake.startHolding()
    let library = makeLibrary(fake)

    let first = partFolder(card).appendingPathComponent(".f00000", isDirectory: true)
    let third = partFolder(card).appendingPathComponent(".f00002", isDirectory: true)
    let load = Task { try await library.load(card) }
    try await waitUntil {
      let firstNames = (try? FileManager.default.contentsOfDirectory(atPath: first.path)) ?? []
      let thirdNames = (try? FileManager.default.contentsOfDirectory(atPath: third.path)) ?? []
      return fake.heldCount == 2
        && firstNames.filter { $0.allSatisfy { $0.isNumber } }.count == 2
        && thirdNames.filter { $0.allSatisfy { $0.isNumber } }.count == 2
    }
    await library.pause(card)
    _ = try? await load.value

    let paused = await library.state(card)
    XCTAssertEqual(paused, .paused(done: 64, of: 96))
    XCTAssertEqual(pieceNames(card, file: 0), ["00000", "00001"])
    XCTAssertEqual(pieceNames(card, file: 2), ["00000", "00001"])

    let before = fake.calls.count
    try await library.resume(card)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
    let later = fake.calls.dropFirst(before)
    XCTAssertEqual(later.count, 2, "Only the two pieces of the file that was stopped are fetched again.")
    XCTAssertEqual(Set(later.compactMap { FakeSession.filePath(in: $0.url) }), ["voices/en.onnx"])
    let saved = try Data(contentsOf: readyFolder(card).appendingPathComponent("voices/en.onnx"))
    XCTAssertEqual(saved, parts[1].payload)
  }

  /// The app was ended between two files: the first is joined and marked, the second has one piece, the third has
  /// nothing.
  func testAppEndedBetweenFilesKeepsTheCheckedOne() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let part = partFolder(card)
    let first = part.appendingPathComponent(".f00000", isDirectory: true)
    try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
    try parts[0].payload.write(to: first.appendingPathComponent("model.gguf"))
    try Data().write(to: first.appendingPathComponent("checked"))
    let second = part.appendingPathComponent(".f00001", isDirectory: true)
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
    try parts[1].payload.subdata(in: 0..<16).write(to: second.appendingPathComponent("00000"))

    let fake = fake(for: parts)
    let library = makeLibrary(fake)
    let before = await library.state(card)
    XCTAssertEqual(before, .paused(done: 48, of: 96))

    try await library.load(card)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
    XCTAssertEqual(
      Set(fake.calls.compactMap { FakeSession.filePath(in: $0.url) }),
      ["voices/en.onnx", "hearing/model.bin"],
      "The checked file is not fetched again."
    )
    let secondRanges = fake.calls
      .filter { FakeSession.filePath(in: $0.url) == "voices/en.onnx" }
      .compactMap { FakeSession.parseRange($0.range) }
    XCTAssertEqual(secondRanges.map(\.lowerBound), [16], "The piece already on disk is not fetched again.")

    let ready = readyFolder(card)
    let saved = try Data(contentsOf: ready.appendingPathComponent("speech.gguf"))
    XCTAssertEqual(saved, parts[0].payload)
    XCTAssertFalse(exists(ready.appendingPathComponent(".f00000")), "No piece folder is left in the model.")
    XCTAssertFalse(exists(ready.appendingPathComponent("checked")), "No mark is left in the model.")
  }

  func testOneWrongHashThrowsOnlyThatFileAway() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
    fake.corruptPath = "voices/en.onnx"
    let library = makeLibrary(fake)

    do {
      try await library.load(card)
      XCTFail("The load should have failed.")
    } catch let failure as PhoneModelFailure {
      XCTAssertEqual(failure, .wrongFile)
    }
    let part = partFolder(card)
    XCTAssertFalse(exists(part.appendingPathComponent(".f00001")), "The wrong file is thrown away.")
    XCTAssertTrue(exists(part.appendingPathComponent(".f00000/checked")), "The file before it stays, checked.")
    XCTAssertTrue(exists(part.appendingPathComponent(".f00002/00001")), "The file after it keeps its pieces.")
    let failed = await library.state(card)
    XCTAssertEqual(failed, .failed(.wrongFile))

    fake.corruptPath = nil
    let before = fake.calls.count
    try await library.load(card)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
    let later = fake.calls.dropFirst(before)
    XCTAssertEqual(later.count, 2, "The next try fetches only the file that was wrong.")
    XCTAssertEqual(Set(later.compactMap { FakeSession.filePath(in: $0.url) }), ["voices/en.onnx"])
  }

  /// A joined file that was never marked as checked is hashed again, not fetched again, when its size is right.
  func testAJoinedFileWithoutItsMarkIsCheckedAgainNotFetched() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let first = partFolder(card).appendingPathComponent(".f00000", isDirectory: true)
    try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
    try parts[0].payload.write(to: first.appendingPathComponent("model.gguf"))

    let fake = fake(for: parts)
    let library = makeLibrary(fake)
    try await library.load(card)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
    XCTAssertEqual(
      Set(fake.calls.compactMap { FakeSession.filePath(in: $0.url) }),
      ["voices/en.onnx", "hearing/model.bin"]
    )
  }

  /// A joined file of the right size but the wrong content is thrown away and fetched again, only it.
  func testAJoinedFileWithTheWrongContentIsFetchedAgain() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let first = partFolder(card).appendingPathComponent(".f00000", isDirectory: true)
    try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
    try Data(repeating: 9, count: 32).write(to: first.appendingPathComponent("model.gguf"))

    let fake = fake(for: parts)
    let library = makeLibrary(fake)
    do {
      try await library.load(card)
      XCTFail("The load should have failed.")
    } catch let failure as PhoneModelFailure {
      XCTAssertEqual(failure, .wrongFile)
    }
    XCTAssertFalse(exists(first), "The wrong joined file is thrown away.")

    let before = fake.calls.count
    try await library.load(card)
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
    let later = fake.calls.dropFirst(before)
    XCTAssertEqual(Set(later.compactMap { FakeSession.filePath(in: $0.url) }), ["speech.gguf"])
  }

  func testDeleteFreesEveryFile() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
    let library = makeLibrary(fake)
    try await library.load(card)

    let before = await library.usedBytes()
    XCTAssertGreaterThan(before, 96)
    try await library.delete(card)
    let after = await library.usedBytes()
    XCTAssertEqual(after, 0)
    let state = await library.state(card)
    XCTAssertEqual(state, .none)
    let folderAnswer = await library.folder(card)
    XCTAssertNil(folderAnswer)
  }

  func testAFileRemovedLaterMeansNotReady() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
    let library = makeLibrary(fake)
    try await library.load(card)
    try FileManager.default.removeItem(at: readyFolder(card).appendingPathComponent("hearing/model.bin"))

    let state = await library.state(card)
    XCTAssertEqual(state, .none, "A model with a file gone is not ready, even when it was ready a moment ago.")
    let folderAnswer = await library.folder(card)
    XCTAssertNil(folderAnswer)
    let path = await library.path(card)
    XCTAssertNil(path)

    let fresh = PhoneLibrary(folder: folder, session: fake, pieceBytes: 16)
    let freshState = await fresh.state(card)
    XCTAssertEqual(freshState, .none)
    let freshFolder = await fresh.folder(card)
    XCTAssertNil(freshFolder)
  }

  func testTwoAppsDoNotLoadTheSameFilesAtOnce() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
    fake.holdPaths = Set(parts.map(\.path))
    fake.startHolding()
    let first = makeLibrary(fake)
    let second = PhoneLibrary(folder: folder, session: fake, pieceBytes: 16, who: "other-app")

    let load = Task { try await first.load(card) }
    try await waitUntil { fake.heldCount > 0 }
    do {
      try await second.load(card)
      XCTFail("The second app should have been refused.")
    } catch let failure as PhoneModelFailure {
      XCTAssertEqual(failure, .other("Another app is getting this model."))
    }
    fake.releaseAll()
    try await load.value
    let state = await first.state(card)
    XCTAssertEqual(state, .ready)
  }

  // MARK: - Refusals

  func testACardWhoseSumOrHashDoesNotFitIsRefused() async throws {
    let parts = threeParts()
    let files = parts.map(file)
    let sum = files.reduce(Int64(0)) { $0 + $1.bytes }
    let goodHash = PhoneModelCard.sha256(of: files)
    let words = "The model's card does not match its files."
    let fake = fake(for: parts)

    func card(bytes: Int64, sha256: String) -> PhoneModelCard {
      PhoneModelCard(
        name: "Voice model", maker: "Test maker", country: "Test country", licence: "MIT",
        repo: "test/voice-kit", commit: Self.commit, file: "", bytes: bytes, sha256: sha256,
        usesTools: false, files: files
      )
    }

    let badCards = [
      card(bytes: sum - 1, sha256: goodHash),
      card(bytes: sum + 1, sha256: goodHash),
      card(bytes: sum, sha256: String(repeating: "0", count: 64)),
    ]
    for bad in badCards {
      let library = makeLibrary(fake)
      do {
        try await library.load(bad)
        XCTFail("The card should have been refused.")
      } catch let failure as PhoneModelFailure {
        XCTAssertEqual(failure, .other(words))
      }
      let state = await library.state(bad)
      XCTAssertEqual(state, .failed(.other(words)))
      XCTAssertTrue(fake.calls.isEmpty, "A refused card is refused before anything is fetched.")
    }
  }

  func testEveryBadPathIsRefused() async throws {
    let words = "A file of the model has a name the library cannot use."
    let badPaths = [
      "", "/absolute.gguf", "../up.gguf", "voices/../../up.gguf", "back\\slash.gguf",
      ".hidden.gguf", "voices/.hidden", "about.json", "loading.json", "About.json", "Loading.JSON",
      "voices//en.onnx",
    ]
    for path in badPaths {
      let parts = [part(path, 0)]
      let card = makeCard(parts)
      let fake = fake(for: parts)
      let library = makeLibrary(fake)
      do {
        try await library.load(card)
        XCTFail("The path \(path) should have been refused.")
      } catch let failure as PhoneModelFailure {
        XCTAssertEqual(failure, .other(words), path)
      }
      XCTAssertTrue(fake.calls.isEmpty, path)
      let state = await library.state(card)
      guard case .failed = state else {
        return XCTFail("Expected a failure for \(path), saw \(state).")
      }
    }

    let doubles = [["voice.gguf", "voice.gguf"], ["Voice.gguf", "voice.gguf"]]
    for paths in doubles {
      let parts = [part(paths[0], 0), part(paths[1], 32)]
      let card = makeCard(parts)
      let fake = fake(for: parts)
      let library = makeLibrary(fake)
      do {
        try await library.load(card)
        XCTFail("The two paths \(paths) should have been refused.")
      } catch let failure as PhoneModelFailure {
        XCTAssertEqual(failure, .other(words))
      }
      XCTAssertTrue(fake.calls.isEmpty)
    }
  }

  /// Each piece goes as soon as it is written into its file, so no file is ever here twice.
  func testFreeRoomCountsOnlyWhatIsMissing() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
    fake.free = 1024
    let library = makeLibrary(fake)
    let needed = card.bytes + PhoneLibrary.spareBytes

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

  // MARK: - Addresses, secrets and the old JSON

  func testTheListHashIsTheWrittenLines() {
    let files = [
      PhoneModelFile(path: "b.bin", bytes: 2, sha256: "BB"),
      PhoneModelFile(path: "a.bin", bytes: 1, sha256: "AA", repo: "other/repo", commit: "c1"),
    ]
    let text = "a.bin aa 1 other/repo c1\nb.bin bb 2"
    let expected = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(PhoneModelCard.sha256(of: files), expected)
    XCTAssertEqual(
      PhoneModelCard.sha256(of: files),
      "5df20000df356af55784f010445d5c148de4bdc4a2832f0e994cd3cd72addd46"
    )
    XCTAssertEqual(
      PhoneModelCard.sha256(of: Array(files.reversed())),
      expected,
      "The order of the list does not matter."
    )

    // A file may give a commit without a repo; the line carries it all the same.
    let commitOnly = [PhoneModelFile(path: "c.bin", bytes: 3, sha256: "CC", commit: "c2")]
    let commitLine = SHA256.hash(data: Data("c.bin cc 3 c2".utf8)).map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(PhoneModelCard.sha256(of: commitOnly), commitLine)
  }

  func testAFileFromAnotherRepoAsksItsOwnAddress() async throws {
    var parts = threeParts()
    let otherCommit = String(repeating: "b", count: 40)
    parts[1].repo = "voice/maker"
    parts[1].commit = otherCommit
    let card = makeCard(parts)
    let fake = fake(for: parts)
    let library = makeLibrary(fake)
    try await library.load(card)

    let call = try XCTUnwrap(fake.calls.first { FakeSession.filePath(in: $0.url) == "voices/en.onnx" })
    XCTAssertEqual(call.url.host, "huggingface.co")
    XCTAssertEqual(call.url.path, "/voice/maker/resolve/\(otherCommit)/voices/en.onnx")
    let own = try XCTUnwrap(fake.calls.first { FakeSession.filePath(in: $0.url) == "speech.gguf" })
    XCTAssertEqual(own.url.path, "/test/voice-kit/resolve/\(Self.commit)/speech.gguf")
  }

  func testAFileIsAskedByItsOwnNameAndKeptUnderOurs() async throws {
    var parts = threeParts()
    parts[1].from = "maker/casual.wav"
    let card = makeCard(parts)
    // The website knows the file by its own name only.
    var website = parts
    website[1].path = "maker/casual.wav"
    let library = makeLibrary(fake(for: website))
    try await library.load(card)

    let folderAnswer = await library.folder(card)
    let ready = try XCTUnwrap(folderAnswer)
    XCTAssertEqual(try Data(contentsOf: ready.appendingPathComponent("voices/en.onnx")), parts[1].payload)

    let renamed = PhoneModelFile(path: "c.bin", bytes: 3, sha256: "CC", from: "maker/c.bin")
    XCTAssertEqual(PhoneModelCard.sha256(of: [renamed]), Self.hash(Data("c.bin cc 3 maker/c.bin".utf8)))
  }

  /// The voices in the app are the list the crew keeps for both phones, address for address.
  func testTheVoiceIsTheSharedList() throws {
    struct Shared: Decodable {
      struct File: Decodable {
        var name: String
        var url: String
        var bytes: Int64
        var sha256: String
      }
      var licence: String
      var files: [File]
    }
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0..<6 { root.deleteLastPathComponent() }
    let shared = try JSONDecoder().decode(
      Shared.self, from: Data(contentsOf: root.appendingPathComponent("shared/local-voice.json"))
    )
    let card = try XCTUnwrap(PhoneModelCard.voices.first)
    XCTAssertNil(card.refusal())
    XCTAssertEqual(card.licence, shared.licence)
    let files = try XCTUnwrap(card.files)
    XCTAssertEqual(files.count, shared.files.count)
    for (file, wanted) in zip(files, shared.files) {
      XCTAssertEqual(file.path, wanted.name)
      XCTAssertEqual(file.bytes, wanted.bytes)
      XCTAssertEqual(file.sha256, wanted.sha256)
      let address = "https://huggingface.co/\(file.repo ?? card.repo)/resolve/\(file.commit ?? card.commit)/\(file.from ?? file.path)"
      XCTAssertEqual(address, wanted.url)
    }
  }

  func testAFileWithARepoOnlyUsesTheCardsCommit() async throws {
    var parts = threeParts()
    parts[1].repo = "voice/maker"
    let card = makeCard(parts)
    let fake = fake(for: parts)
    let library = makeLibrary(fake)
    try await library.load(card)
    let call = try XCTUnwrap(fake.calls.first { FakeSession.filePath(in: $0.url) == "voices/en.onnx" })
    XCTAssertEqual(call.url.path, "/voice/maker/resolve/\(Self.commit)/voices/en.onnx")
  }

  func testTheSecretGoesOnlyToHuggingFaceForEveryFile() async throws {
    let parts = threeParts()
    let card = makeCard(parts)
    let fake = fake(for: parts)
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
    let state = await library.state(card)
    XCTAssertEqual(state, .ready)
  }

  func testOldJSONWithoutFilesReadsAndWritesAsBefore() throws {
    let text = """
      {"name":"Old model","maker":"Test maker","country":"Test country","licence":"MIT","repo":"test/model-GGUF","commit":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","file":"model.gguf","bytes":64,"sha256":"1111111111111111111111111111111111111111111111111111111111111111","usesTools":false}
      """
    let data = Data(text.utf8)
    let card = try JSONDecoder().decode(PhoneModelCard.self, from: data)
    XCTAssertNil(card.files)
    XCTAssertEqual(card.name, "Old model")
    XCTAssertEqual(card.bytes, 64)
    XCTAssertEqual(card.sha256, String(repeating: "1", count: 64))

    let written = try JSONEncoder().encode(card)
    XCTAssertEqual(try canonical(written), try canonical(data), "A card of one file writes the same keys as before.")

    let list = try JSONDecoder().decode([PhoneModelCard].self, from: Data("[\(text)]".utf8))
    XCTAssertEqual(list, [card])
  }
}
