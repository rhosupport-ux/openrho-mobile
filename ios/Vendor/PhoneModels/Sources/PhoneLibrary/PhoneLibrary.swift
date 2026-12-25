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
/// The folder holds `<sha256>/model.gguf` and `about.json` for a model of one file that is ready, and
/// `<sha256>/<path>` for every file of a model of several files. While it is fetched, `<sha256>.part/` holds
/// numbered pieces: in the part folder itself for a model of one file, and in one hidden sub-folder per file for a
/// model of several. A finished piece is kept, so a pause or a restart of the app continues from what is on disk.
/// No file locks are used: a small `loading.json` says who is fetching and since when, and is ignored after
/// fifteen minutes without change.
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
  /// The mark beside a joined file that says it was checked. It goes before the model folder is moved into place.
  private static let checkedName = "checked"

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
      if case .ready = known, !Self.folderIsReady(card, at: readyFolder(sha)) {
        // The other app removed a file of it. Say so at once instead of pointing at a model that is gone.
        current[sha] = PhoneModelState.none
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

  /// The model file, only when it is ready. Nil for a model of several files: use `folder(_:)` and its paths.
  public func path(_ card: PhoneModelCard) -> URL? {
    remember(card)
    if let files = card.files, !files.isEmpty { return nil }
    let model = readyFolder(card.sha256).appendingPathComponent("model.gguf")
    return FileManager.default.fileExists(atPath: model.path) ? model : nil
  }

  /// The model's folder, only when every file of it is there with its size.
  public func folder(_ card: PhoneModelCard) -> URL? {
    remember(card)
    let ready = readyFolder(card.sha256)
    if let files = card.files, !files.isEmpty {
      for file in files {
        let path = ready.appendingPathComponent(file.path)
        guard FileManager.default.fileExists(atPath: path.path), Self.fileSize(path) == file.bytes else {
          return nil
        }
      }
      return ready
    }
    let model = ready.appendingPathComponent("model.gguf")
    return FileManager.default.fileExists(atPath: model.path) ? ready : nil
  }

  /// Every model whose files are all here and checked.
  public func ready() -> [PhoneModelCard] {
    snapshot().filter { $0.state == .ready }.map(\.card)
  }

  /// The models that can answer in a chat now. A model of several files is a voice or an ear: it is no chat model.
  public func chatModels() -> [PhoneModelCard] {
    ready().filter { $0.files?.isEmpty != false }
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
    let done = doneBytes(card)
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
    current[sha] = PhoneModelState.none
    broadcast()
  }

  // MARK: - The fetch

  private func run(_ card: PhoneModelCard, allowsCellular: Bool, token: String?) async throws {
    let sha = card.sha256.lowercased()
    // A card whose list does not add up is refused before anything is asked of the network.
    if let refusal = card.refusal() {
      setState(.failed(refusal), for: card)
      throw refusal
    }
    if Self.folderIsReady(card, at: readyFolder(sha)) {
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
    // What is already here takes no more room. Joining needs no second copy: each piece goes as soon as it is
    // written, so there is only ever one piece twice, and the spare room holds that.
    let needed = Self.added(max(0, card.bytes - doneBytes(card)), Self.spareBytes)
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
        current[sha] = .paused(done: doneBytes(card), of: card.bytes)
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
    let places = self.places(for: card, part: part)
    var missing: [PieceJob] = []
    var done: Int64 = 0
    var toJoin: [FilePlace] = []
    for place in places {
      let file = place.file
      if place.mark {
        try FileManager.default.createDirectory(at: place.folder, withIntermediateDirectories: true)
      }
      let joined = place.folder.appendingPathComponent("model.gguf")
      var joinedSize = Self.fileSize(joined)
      if place.mark, joinedSize == 0, !FileManager.default.fileExists(atPath: joined.path) {
        // An app that was ended while the files were being put at their paths left this one there already.
        let arranged = part.appendingPathComponent(file.path)
        if Self.fileSize(arranged) == file.bytes {
          try FileManager.default.moveItem(at: arranged, to: joined)
          joinedSize = file.bytes
        }
      }
      if joinedSize == file.bytes {
        // Joined already. It is read again only when it was not marked as checked.
        let mark = place.folder.appendingPathComponent(Self.checkedName)
        if place.mark, FileManager.default.fileExists(atPath: mark.path) {
          done += file.bytes
          continue
        }
        done += file.bytes
        toJoin.append(place)
        continue
      }
      let pieces = Self.joinedPieces(part: place.folder, pieceBytes: pieceBytes, total: file.bytes)
      done += min(file.bytes, Int64(pieces) * pieceBytes)
      for index in pieces..<pieceCount(for: file.bytes) {
        let destination = place.folder.appendingPathComponent(Self.pieceName(index))
        let expected = pieceLength(index: index, total: file.bytes)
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
            file: file,
            destination: destination,
            range: range(index: index, total: file.bytes),
            expected: expected
          )
        )
      }
      toJoin.append(place)
    }
    // Every missing piece of every file goes to the session in one call, so a free download hands them all over at
    // once and iOS keeps going with all of them while the app sleeps.
    setState(.loading(done: done, of: card.bytes), for: card)
    if !missing.isEmpty {
      try await fetch(missing, card: card, part: part, allowsCellular: allowsCellular, token: token)
    }
    setState(.checking, for: card)
    let pieceBytes = self.pieceBytes
    for place in toJoin {
      let count = pieceCount(for: place.file.bytes)
      // Seconds of reading and writing: not on the actor, or a chat asking for its model would wait for it.
      let hash = try await Task.detached {
        try Self.join(part: place.folder, count: count, pieceBytes: pieceBytes, total: place.file.bytes)
      }.value
      guard hash == place.file.sha256.lowercased() else {
        // Only this file is thrown away. The files before it stay checked, and the next try fetches only it.
        try? FileManager.default.removeItem(at: place.folder)
        throw PhoneModelFailure.wrongFile
      }
      if place.mark {
        try Data().write(to: place.folder.appendingPathComponent(Self.checkedName))
      }
    }
    try? FileManager.default.removeItem(at: part.appendingPathComponent("loading.json"))
    try moveIntoPlace(card, part: part, places: places)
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
        self.setState(.loading(done: self.doneBytes(card), of: card.bytes), for: card)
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
    let repo = job.file.repo ?? card.repo
    guard let resolve = resolveURL(card: card, file: job.file) else {
      throw PhoneModelFailure.other("The address of the model is not valid.")
    }
    // Without a secret iOS may follow the website's redirect itself, so every piece gets a fresh address even
    // while the app sleeps.
    let base = token == nil ? resolve : try await signedAddress(
      resolve: resolve, repo: repo, token: token, session: session, allowsCellular: allowsCellular)
    try Task.checkCancellation()
    let result = try await session.perform(
      PhoneDownloadGuard.request(url: base, range: job.range, secret: token),
      writeBodyTo: job.destination,
      allowsCellular: allowsCellular
    )
    if let failure = PhoneLibraryHTTP.failure(for: result, repo: repo) {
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
    repo: String,
    token: String?,
    session: any PhoneLibrarySession,
    allowsCellular: Bool
  ) async throws -> URL {
    let head = try await session.perform(
      PhoneDownloadGuard.request(url: resolve, range: "bytes=0-0", secret: token),
      writeBodyTo: nil,
      allowsCellular: allowsCellular
    )
    if let failure = PhoneLibraryHTTP.failure(for: head, repo: repo) {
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
    if Self.folderIsReady(card, at: readyFolder(card.sha256)) {
      return .ready
    }
    let done = doneBytes(card)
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

  /// Bytes of the card that are on disk: whole pieces of every file, and the whole pieces of a file that was being
  /// joined when the app ended. The progress of the whole card is one sum.
  private func doneBytes(_ card: PhoneModelCard) -> Int64 {
    let part = partFolder(card.sha256.lowercased())
    guard let files = card.files, !files.isEmpty else {
      return Self.partBytes(part: part, pieceBytes: pieceBytes, total: card.bytes)
    }
    var total: Int64 = 0
    for (index, file) in files.enumerated() {
      let sub = part.appendingPathComponent(Self.fileFolder(index), isDirectory: true)
      total = Self.added(total, Self.partBytes(part: sub, pieceBytes: pieceBytes, total: file.bytes))
    }
    return total
  }

  /// Whole bytes on disk in one file's part folder: finished pieces, and the whole pieces of a file that was being
  /// joined. The last part of a joined file counts only when the file is whole.
  private static func partBytes(part: URL, pieceBytes: Int64, total: Int64) -> Int64 {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: part.path) else {
      return 0
    }
    var done: Int64 = 0
    for name in names where name.allSatisfy({ $0.isNumber }) {
      done += fileSize(part.appendingPathComponent(name))
    }
    let model = min(fileSize(part.appendingPathComponent("model.gguf")), total)
    return done + (model >= total ? total : model / pieceBytes * pieceBytes)
  }

  /// A sum that stops at the largest number instead of trapping.
  private static func added(_ a: Int64, _ b: Int64) -> Int64 {
    let (sum, overflow) = a.addingReportingOverflow(b)
    return overflow ? Int64.max : sum
  }

  /// Where one file of a model of several files keeps its pieces and its joined self. It starts with a dot, which
  /// no file of a card may do, so a stranger's path can never stand where this folder stands.
  private static func fileFolder(_ index: Int) -> String {
    String(format: ".f%05d", index)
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

  private static func resolveURL(card: PhoneModelCard, file: PhoneModelFile) -> URL? {
    let repo = PhoneModelBan.escaped(file.repo ?? card.repo)
    let commit = file.commit ?? card.commit
    let path = PhoneModelBan.escaped(file.from ?? file.path)
    return URL(string: "https://huggingface.co/\(repo)/resolve/\(commit)/\(path)")
  }

  /// Every file of the card is in this folder with its size. For a model of one file, the one file is model.gguf.
  private static func folderIsReady(_ card: PhoneModelCard, at url: URL) -> Bool {
    let manager = FileManager.default
    if let files = card.files, !files.isEmpty {
      for file in files {
        let path = url.appendingPathComponent(file.path)
        guard manager.fileExists(atPath: path.path), fileSize(path) == file.bytes else {
          return false
        }
      }
      return true
    }
    return manager.fileExists(atPath: url.appendingPathComponent("model.gguf").path)
  }

  /// Where each file of the card is fetched and joined: the part folder itself for a model of one file, as before,
  /// and one sub-folder per file for a model of several files.
  private func places(for card: PhoneModelCard, part: URL) -> [FilePlace] {
    if let files = card.files, !files.isEmpty {
      return files.enumerated().map { index, file in
        FilePlace(
          file: file,
          folder: part.appendingPathComponent(Self.fileFolder(index), isDirectory: true),
          mark: true
        )
      }
    }
    let file = PhoneModelFile(path: card.file, bytes: card.bytes, sha256: card.sha256)
    return [FilePlace(file: file, folder: part, mark: false)]
  }

  /// Puts every file at its path inside the part folder, then moves the whole folder into place in one step, so a
  /// model folder never appears half written.
  private func moveIntoPlace(_ card: PhoneModelCard, part: URL, places: [FilePlace]) throws {
    let manager = FileManager.default
    let ready = readyFolder(card.sha256)
    if Self.folderIsReady(card, at: ready) {
      // The other app finished first; its files were checked before they were moved into place.
      try? manager.removeItem(at: part)
      return
    }
    if card.files?.isEmpty == false {
      for place in places {
        let joined = place.folder.appendingPathComponent("model.gguf")
        let destination = part.appendingPathComponent(place.file.path)
        if manager.fileExists(atPath: joined.path) {
          if manager.fileExists(atPath: destination.path) {
            try? manager.removeItem(at: destination)
          }
          try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
          try manager.moveItem(at: joined, to: destination)
        }
        // The per-file folder holds our pieces and our mark only. A model folder holds its files only.
        try? manager.removeItem(at: place.folder)
      }
    }
    if manager.fileExists(atPath: ready.path) {
      // A folder that is there but not complete is not a model: replace it.
      try? manager.removeItem(at: ready)
    }
    try manager.moveItem(at: part, to: ready)
  }
}

/// One piece to fetch: which file it belongs to, where it goes, which bytes, and how many bytes it must be.
private struct PieceJob: Sendable {
  let index: Int
  let file: PhoneModelFile
  let destination: URL
  let range: String
  let expected: Int64
}

/// Where one file of a card is fetched and joined, and whether its checked mark is kept beside it.
private struct FilePlace: Sendable {
  let file: PhoneModelFile
  let folder: URL
  let mark: Bool
}

/// The note in the part folder: who is fetching, and since when.
private struct PhoneModelClaim: Codable {
  var who: String
  var since: Double
}

/// Another app of ours is fetching this file right now. Not a failure of the download.
private struct PhoneClaimRefused: Error {}
