import CryptoKit
import Foundation

/// One change of one model's state, for a screen that watches `states()`.
public struct PhoneModelUpdate: Equatable, Sendable {
  public var card: PhoneModelCard
  public var state: PhoneModelState

  public init(card: PhoneModelCard, state: PhoneModelState) {
    self.card = card
    self.state = state
  }
}

/// Fetches, checks, keeps and deletes model files in one folder that two of our apps may share.
///
/// The folder holds `<sha256>/model.gguf` and `about.json` for a model that is ready, and `<sha256>.part/` with
/// numbered pieces while it is being fetched. A finished piece is kept, so a pause or a restart of the app
/// continues from what is on disk. No file locks are used: a small `loading.json` says who is fetching and since
/// when, and is ignored after fifteen minutes without change.
public actor PhoneLibrary {
  /// A piece of a model file. 64 MB.
  public static let defaultPieceBytes: Int64 = 64 * 1024 * 1024
  /// Room kept free beside a model while it is fetched and joined. 500 MB.
  public static let spareBytes: Int64 = 500 * 1024 * 1024
  /// How long another app's note counts before it is ignored. Fifteen minutes.
  public static let claimSeconds: Double = 15 * 60
  /// How many pieces of a file behind a sign-in are asked for at the same time: their addresses run out, so they
  /// are fetched just before use. A free file's pieces are all handed over at once, because iOS goes on with what
  /// it was given while the app sleeps, and with nothing else.
  public static let atOnceSignedIn = 3

  private let folder: URL
  private let session: any PhoneLibrarySession
  private let pieceBytes: Int64
  private let who: String
  private var current: [String: PhoneModelState] = [:]
  private var cards: [String: PhoneModelCard] = [:]
  private var loads: [String: Task<Void, any Error>] = [:]
  private var paused: Set<String> = []
  private var stopping: Set<String> = []
  private var watchers: [UUID: AsyncStream<[PhoneModelUpdate]>.Continuation] = [:]

  /// - Parameters:
  ///   - folder: the models folder. On iPhone this is the shared App Group folder; tests use a temporary one.
  ///   - session: the real downloader in the app, a fake in tests.
  ///   - pieceBytes: 64 MB. Smaller only in tests.
  ///   - who: the name written in `loading.json`. The app's own name is used when this is nil.
  public init(
    folder: URL,
    session: any PhoneLibrarySession,
    pieceBytes: Int64 = PhoneLibrary.defaultPieceBytes,
    who: String? = nil
  ) {
    self.folder = folder
    self.session = session
    self.pieceBytes = max(1, pieceBytes)
    self.who = who ?? PhoneLibrary.defaultWho
  }

  /// The app, not the process: an app that was ended in the middle must not be locked out by its own old note.
  private static var defaultWho: String {
    Bundle.main.bundleIdentifier ?? "phone-library"
  }

  // MARK: - What is on the phone

  public func state(_ card: PhoneModelCard) -> PhoneModelState {
    let sha = card.sha256.lowercased()
    if let known = current[sha] {
      if case .ready = known, !FileManager.default.fileExists(atPath: readyFolder(sha).appendingPathComponent("model.gguf").path) {
        // The other app removed it. Say so at once instead of pointing at a file that is gone.
        current[sha] = .none
        return .none
      }
      return known
    }
    return diskState(card)
  }

  /// Every state change of the models we offer, newest last. The first answer is the state right now.
  public func states() -> AsyncStream<[PhoneModelUpdate]> {
    let id = UUID()
    let (stream, continuation) = AsyncStream<[PhoneModelUpdate]>.makeStream()
    watchers[id] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { await self?.stopWatching(id) }
    }
    continuation.yield(snapshot())
    return stream
  }

  /// The model file, only when it is ready.
  public func path(_ card: PhoneModelCard) -> URL? {
    remember(card)
    let model = readyFolder(card.sha256).appendingPathComponent("model.gguf")
    return FileManager.default.fileExists(atPath: model.path) ? model : nil
  }

  /// The models that can answer now.
  public func ready() -> [PhoneModelCard] {
    snapshot().filter { $0.state == .ready }.map(\.card)
  }

  /// Everything the models take in the folder, in bytes.
  public func usedBytes() -> Int64 {
    Self.sizeOfItem(folder)
  }

  // MARK: - Getting and removing

  /// Fetches what is missing and makes the model ready. Pieces already on disk are not fetched again.
  public func load(
    _ card: PhoneModelCard,
    allowsCellular: Bool = false,
    token: String? = nil
  ) async throws {
    let sha = card.sha256.lowercased()
    remember(card)
    if let running = loads[sha] {
      try await running.value
      return
    }
    paused.remove(sha)
    stopping.remove(sha)
    let task: Task<Void, any Error> = Task {
      try await self.run(card, allowsCellular: allowsCellular, token: token)
    }
    loads[sha] = task
    do {
      try await task.value
    } catch {
      loads[sha] = nil
      if paused.contains(sha) || stopping.contains(sha) || error is CancellationError {
        return
      }
      throw error
    }
    loads[sha] = nil
  }

  /// Stops the fetch and keeps the finished pieces. What was in flight is fetched again on resume.
  public func pause(_ card: PhoneModelCard) async {
    let sha = card.sha256.lowercased()
    remember(card)
    // Everything is here and being checked: a few seconds, and nothing left to stop.
    if current[sha] == .checking { return }
    paused.insert(sha)
    var wasLoading = false
    if let running = loads[sha] {
      wasLoading = true
      running.cancel()
      await session.cancelDownloads(in: partFolder(sha))
      _ = try? await running.value
      loads[sha] = nil
    }
    let done = pieceBytesOnDisk(sha)
    if current[sha] != .ready, wasLoading || done > 0 {
      current[sha] = .paused(done: done, of: card.bytes)
    }
    broadcast()
  }

  /// Goes on with what is missing.
  public func resume(
    _ card: PhoneModelCard,
    allowsCellular: Bool = false,
    token: String? = nil
  ) async throws {
    paused.remove(card.sha256.lowercased())
    try await load(card, allowsCellular: allowsCellular, token: token)
  }

  /// Removes the model and its pieces, and frees the space.
  public func delete(_ card: PhoneModelCard) async throws {
    let sha = card.sha256.lowercased()
    remember(card)
    paused.remove(sha)
    stopping.insert(sha)
    defer { stopping.remove(sha) }
    if let running = loads[sha] {
      running.cancel()
      await session.cancelDownloads(in: partFolder(sha))
      _ = try? await running.value
      loads[sha] = nil
    }
    let manager = FileManager.default
    for url in [readyFolder(sha), partFolder(sha)] where manager.fileExists(atPath: url.path) {
      try manager.removeItem(at: url)
    }
    current[sha] = .none
    broadcast()
  }

  // MARK: - The fetch

  private func run(_ card: PhoneModelCard, allowsCellular: Bool, token: String?) async throws {
    let sha = card.sha256.lowercased()
    let model = readyFolder(sha).appendingPathComponent("model.gguf")
    if FileManager.default.fileExists(atPath: model.path) {
      setState(.ready, for: card)
      return
    }
    if !allowsCellular, await session.isCellular() {
      let failure = PhoneModelFailure.needsWiFi
      setState(.failed(failure), for: card)
      throw failure
    }
    if await session.isOffline() {
      let failure = PhoneModelFailure.offline
      setState(.failed(failure), for: card)
      throw failure
    }
    do {
      try makeFolder()
    } catch {
      let failure = PhoneModelFailure.other("The folder for models could not be made.")
      setState(.failed(failure), for: card)
      throw failure
    }
    let free = (try? await session.freeBytes(in: folder)) ?? 0
    // What is already here takes no more room.
    let needed = max(0, card.bytes - pieceBytesOnDisk(sha)) + Self.spareBytes
    if free < needed {
      let failure = PhoneModelFailure.noSpace(needed: needed, free: free)
      setState(.failed(failure), for: card)
      throw failure
    }
    let part = partFolder(sha)
    do {
      try prepare(part: part)
      try claim(part: part)
      // The whole card, so a restart or our other app knows what this is, half fetched or ready.
      try JSONEncoder().encode(card).write(to: part.appendingPathComponent("about.json"), options: .atomic)
      try await performLoad(card, part: part, allowsCellular: allowsCellular, token: token)
      releaseClaim(part: part)
    } catch is PhoneClaimRefused {
      throw PhoneModelFailure.other("Another app is getting this model.")
    } catch {
      releaseClaim(part: part)
      if paused.contains(sha) {
        current[sha] = .paused(done: pieceBytesOnDisk(sha), of: card.bytes)
        broadcast()
        throw CancellationError()
      }
      if stopping.contains(sha) {
        throw CancellationError()
      }
      let failure = PhoneLibraryHTTP.mapped(error)
      setState(.failed(failure), for: card)
      throw failure
    }
  }

  private func performLoad(
    _ card: PhoneModelCard,
    part: URL,
    allowsCellular: Bool,
    token: String?
  ) async throws {
    var missing: [PieceJob] = []
    let joined = Self.joinedPieces(part: part, pieceBytes: pieceBytes, total: card.bytes)
    var done = min(card.bytes, Int64(joined) * pieceBytes)
    for index in joined..<pieceCount(for: card.bytes) {
      let destination = part.appendingPathComponent(Self.pieceName(index))
      let expected = pieceLength(index: index, total: card.bytes)
      let have = Self.fileSize(destination)
      if have == expected {
        done += expected
        continue
      }
      if have != 0 {
        try? FileManager.default.removeItem(at: destination)
      }
      missing.append(
        PieceJob(
          index: index,
          destination: destination,
          range: range(index: index, total: card.bytes),
          expected: expected
        )
      )
    }
    setState(.loading(done: done, of: card.bytes), for: card)
    if !missing.isEmpty {
      try await fetch(missing, card: card, part: part, allowsCellular: allowsCellular, token: token)
    }
    setState(.checking, for: card)
    let count = pieceCount(for: card.bytes)
    // Seconds of reading and writing: not on the actor, or a chat asking for its model would wait for it.
    let pieceBytes = self.pieceBytes
    let hash = try await Task.detached {
      try Self.join(part: part, count: count, pieceBytes: pieceBytes, total: card.bytes)
    }.value
    guard hash == card.sha256.lowercased() else {
      try? FileManager.default.removeItem(at: part)
      throw PhoneModelFailure.wrongFile
    }
    try? FileManager.default.removeItem(at: part.appendingPathComponent("loading.json"))
    let ready = readyFolder(card.sha256)
    let manager = FileManager.default
    if manager.fileExists(atPath: ready.path) {
      // The other app finished first; its file was checked before it was moved into place.
      try? manager.removeItem(at: part)
    } else {
      try manager.moveItem(at: part, to: ready)
    }
    setState(.ready, for: card)
  }

  private func fetch(
    _ jobs: [PieceJob],
    card: PhoneModelCard,
    part: URL,
    allowsCellular: Bool,
    token: String?
  ) async throws {
    let session = self.session
    let width = token == nil ? jobs.count : Self.atOnceSignedIn
    var next = 0
    try await withThrowingTaskGroup(of: Int.self) { group in
      while next < jobs.count, next < width {
        let job = jobs[next]
        next += 1
        group.addTask {
          try await Self.downloadPiece(
            job,
            card: card,
            token: token,
            session: session,
            allowsCellular: allowsCellular
          )
          return job.index
        }
      }
      while true {
        let finished = try await group.next()
        if finished == nil {
          break
        }
        try? self.writeClaim(part: part)
        self.setState(.loading(done: self.pieceBytesOnDisk(card.sha256), of: card.bytes), for: card)
        if next < jobs.count {
          let job = jobs[next]
          next += 1
          group.addTask {
            try await Self.downloadPiece(
              job,
              card: card,
              token: token,
              session: session,
              allowsCellular: allowsCellular
            )
            return job.index
          }
        }
      }
    }
  }

  /// Asks the website where the file is, then fetches one piece from the file host. The sign-in secret goes to
  /// huggingface.co only, never to the file host it points at.
  private static func downloadPiece(
    _ job: PieceJob,
    card: PhoneModelCard,
    token: String?,
    session: any PhoneLibrarySession,
    allowsCellular: Bool
  ) async throws {
    guard let resolve = resolveURL(card: card) else {
      throw PhoneModelFailure.other("The address of the model is not valid.")
    }
    // Without a secret iOS may follow the website's redirect itself, so every piece gets a fresh address even
    // while the app sleeps.
    let base = token == nil ? resolve : try await signedAddress(
      resolve: resolve, card: card, token: token, session: session, allowsCellular: allowsCellular)
    try Task.checkCancellation()
    let result = try await session.perform(
      PhoneDownloadGuard.request(url: base, range: job.range, secret: token),
      writeBodyTo: job.destination,
      allowsCellular: allowsCellular
    )
    if let failure = PhoneLibraryHTTP.failure(for: result, repo: card.repo) {
      try? FileManager.default.removeItem(at: job.destination)
      throw failure
    }
    guard fileSize(job.destination) == job.expected else {
      try? FileManager.default.removeItem(at: job.destination)
      throw PhoneModelFailure.other("A piece of the file came back the wrong size.")
    }
  }

  /// Where the file host keeps a file behind a sign-in. Only this question carries the secret.
  private static func signedAddress(
    resolve: URL,
    card: PhoneModelCard,
    token: String?,
    session: any PhoneLibrarySession,
    allowsCellular: Bool
  ) async throws -> URL {
    let head = try await session.perform(
      PhoneDownloadGuard.request(url: resolve, range: "bytes=0-0", secret: token),
      writeBodyTo: nil,
      allowsCellular: allowsCellular
    )
    if let failure = PhoneLibraryHTTP.failure(for: head, repo: card.repo) {
      throw failure
    }
    if head.status == 200 || head.status == 206 {
      // The website served the file itself. Use the address the answer really came from.
      return head.url
    }
    guard let text = head.header("location"), let url = URL(string: text, relativeTo: resolve)?.absoluteURL else {
      throw PhoneModelFailure.other("The website did not say where the file is.")
    }
    return url
  }

  /// How many pieces already stand in the joined file. A piece is removed only after all of it was written, so what
  /// is there in full can be trusted; the hash at the end is over every byte anyway.
  private static func joinedPieces(part: URL, pieceBytes: Int64, total: Int64) -> Int {
    let size = fileSize(part.appendingPathComponent("model.gguf"))
    return Int(size >= total ? (total + pieceBytes - 1) / pieceBytes : size / pieceBytes)
  }

  /// Appends the pieces into one file, hashing as it goes, and removes each piece after it is written, so a model
  /// never needs its own size twice. Goes on where an app that was ended in the middle stopped.
  private static func join(part: URL, count: Int, pieceBytes: Int64, total: Int64) throws -> String {
    let manager = FileManager.default
    let model = part.appendingPathComponent("model.gguf")
    let joined = joinedPieces(part: part, pieceBytes: pieceBytes, total: total)
    if joined == 0 {
      guard manager.createFile(atPath: model.path, contents: nil) else {
        throw PhoneModelFailure.other("The file could not be written.")
      }
    }
    let output = try FileHandle(forUpdating: model)
    defer { try? output.close() }
    var hasher = SHA256()
    try output.truncate(atOffset: UInt64(min(total, Int64(joined) * pieceBytes)))
    try output.seek(toOffset: 0)
    try eachChunk(of: output) { hasher.update(data: $0) }
    for index in joined..<count {
      let piece = part.appendingPathComponent(pieceName(index))
      let input = try FileHandle(forReadingFrom: piece)
      defer { try? input.close() }
      try eachChunk(of: input) { chunk in
        hasher.update(data: chunk)
        try output.write(contentsOf: chunk)
      }
      try manager.removeItem(at: piece)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// One megabyte at a time, each let go before the next: gigabytes pass through here.
  private static func eachChunk(of file: FileHandle, _ body: (Data) throws -> Void) throws {
    while try autoreleasepool(invoking: {
      guard let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty else { return false }
      try body(chunk)
      return true
    }) {}
  }

  // MARK: - The folder

  private func makeFolder() throws {
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    var root = folder
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? root.setResourceValues(values)
  }

  private func prepare(part: URL) throws {
    try makeFolder()
    try FileManager.default.createDirectory(at: part, withIntermediateDirectories: true)
  }

  private func claim(part: URL) throws {
    let url = part.appendingPathComponent("loading.json")
    if let data = try? Data(contentsOf: url),
       let other = try? JSONDecoder().decode(PhoneModelClaim.self, from: data),
       other.who != who,
       Date().timeIntervalSince1970 - other.since < Self.claimSeconds {
      throw PhoneClaimRefused()
    }
    try writeClaim(part: part)
  }

  private func writeClaim(part: URL) throws {
    let claim = PhoneModelClaim(who: who, since: Date().timeIntervalSince1970)
    let data = try JSONEncoder().encode(claim)
    try data.write(to: part.appendingPathComponent("loading.json"), options: .atomic)
  }

  private func releaseClaim(part: URL) {
    try? FileManager.default.removeItem(at: part.appendingPathComponent("loading.json"))
  }

  private func diskState(_ card: PhoneModelCard) -> PhoneModelState {
    let sha = card.sha256.lowercased()
    if FileManager.default.fileExists(atPath: readyFolder(sha).appendingPathComponent("model.gguf").path) {
      return .ready
    }
    let done = pieceBytesOnDisk(sha)
    if done > 0 {
      return .paused(done: done, of: card.bytes)
    }
    return .none
  }

  private func setState(_ state: PhoneModelState, for card: PhoneModelCard) {
    current[card.sha256.lowercased()] = state
    broadcast()
  }

  private func snapshot() -> [PhoneModelUpdate] {
    var list = PhoneModelCard.picked
    var seen = Set(list.map(\.sha256))
    for card in cardsOnDisk() where cards[card.sha256.lowercased()] == nil { remember(card) }
    for (sha, card) in cards.sorted(by: { $0.value.name < $1.value.name }) where !seen.contains(sha) {
      list.append(card)
      seen.insert(sha)
    }
    return list.map { PhoneModelUpdate(card: $0, state: state($0)) }
  }

  /// Models in the folder, by the `about.json` beside them. A folder whose name is not its card's hash is not ours.
  private func cardsOnDisk() -> [PhoneModelCard] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.compactMap { name in
      let about = folder.appendingPathComponent(name).appendingPathComponent("about.json")
      guard let data = try? Data(contentsOf: about), let card = try? JSONDecoder().decode(PhoneModelCard.self, from: data),
            [card.sha256.lowercased(), card.sha256.lowercased() + ".part"].contains(name) else { return nil }
      return card
    }
  }

  private func remember(_ card: PhoneModelCard) {
    cards[card.sha256.lowercased()] = card
  }

  private func broadcast() {
    let updates = snapshot()
    for continuation in watchers.values {
      continuation.yield(updates)
    }
  }

  private func stopWatching(_ id: UUID) {
    watchers[id] = nil
  }

  private func readyFolder(_ sha: String) -> URL {
    folder.appendingPathComponent(sha.lowercased(), isDirectory: true)
  }

  private func partFolder(_ sha: String) -> URL {
    folder.appendingPathComponent(sha.lowercased() + ".part", isDirectory: true)
  }

  private func pieceCount(for total: Int64) -> Int {
    Int((total + pieceBytes - 1) / pieceBytes)
  }

  private func pieceLength(index: Int, total: Int64) -> Int64 {
    let start = Int64(index) * pieceBytes
    return min(pieceBytes, total - start)
  }

  private func range(index: Int, total: Int64) -> String {
    let start = Int64(index) * pieceBytes
    let end = start + pieceLength(index: index, total: total) - 1
    return "bytes=\(start)-\(end)"
  }

  private func pieceBytesOnDisk(_ sha: String) -> Int64 {
    let part = partFolder(sha)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: part.path) else {
      return 0
    }
    var total: Int64 = 0
    for name in names where name.allSatisfy({ $0.isNumber }) {
      total += Self.fileSize(part.appendingPathComponent(name))
    }
    // An app that was ended while joining left the first pieces in one file.
    let model = Self.fileSize(part.appendingPathComponent("model.gguf"))
    return total + model / pieceBytes * pieceBytes
  }

  private static func pieceName(_ index: Int) -> String {
    String(format: "%05d", index)
  }

  private static func fileSize(_ url: URL) -> Int64 {
    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]) else {
      return 0
    }
    return Int64(values.fileSize ?? 0)
  }

  private static func sizeOfItem(_ url: URL) -> Int64 {
    let manager = FileManager.default
    var isDirectory: ObjCBool = false
    guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
      return 0
    }
    if !isDirectory.boolValue {
      return fileSize(url)
    }
    var total: Int64 = 0
    if let children = try? manager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
      for child in children {
        total += sizeOfItem(child)
      }
    }
    return total
  }

  private static func resolveURL(card: PhoneModelCard) -> URL? {
    let repo = PhoneModelBan.escaped(card.repo)
    let file = PhoneModelBan.escaped(card.file)
    return URL(string: "https://huggingface.co/\(repo)/resolve/\(card.commit)/\(file)")
  }
}

/// One piece to fetch: where it goes, which bytes, and how many bytes it must be.
private struct PieceJob: Sendable {
  let index: Int
  let destination: URL
  let range: String
  let expected: Int64
}

/// The note in the part folder: who is fetching, and since when.
private struct PhoneModelClaim: Codable {
  var who: String
  var since: Double
}

/// Another app of ours is fetching this file right now. Not a failure of the download.
private struct PhoneClaimRefused: Error {}
