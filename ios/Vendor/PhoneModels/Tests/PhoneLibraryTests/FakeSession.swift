import Foundation
import PhoneLibrary

/// A session for tests: answers like the website and its file host, and remembers every call.
final class FakeSession: PhoneLibrarySession, @unchecked Sendable {
  struct Call: Sendable {
    var url: URL
    var authorization: String?
    var range: String?
    var destination: String?
  }

  private let lock = NSLock()
  private var storedCalls: [Call] = []
  private var generations: [String: Int] = [:]
  private var holding = false
  private var held: [CheckedContinuation<Void, Never>] = []

  /// The whole file. A piece is cut out of it.
  var payload = Data()
  /// Free space the folder reports.
  var free: Int64 = 100 * 1024 * 1024 * 1024
  var offline = false
  var cellular = false
  var gated = false
  /// Turns the first byte of the first piece, so the check value does not match.
  var corruptFirstByte = false
  /// What the website's list and file calls answer.
  var apiBody: Data?
  /// Where the website points for the file itself. Not huggingface.co, so the secret must not go there.
  var cdnHost = "https://cdn.test"

  /// Pieces whose first byte is at or after this are held until `releaseAll()`. Nil holds every piece.
  var holdFromByte: Int?

  var calls: [Call] {
    lock.lock()
    defer { lock.unlock() }
    return storedCalls
  }

  var heldCount: Int {
    lock.lock()
    defer { lock.unlock() }
    return held.count
  }

  func startHolding() {
    lock.lock()
    holding = true
    lock.unlock()
  }

  func releaseAll() {
    lock.lock()
    holding = false
    let waiters = held
    held = []
    lock.unlock()
    for waiter in waiters {
      waiter.resume()
    }
  }

  // MARK: - PhoneLibrarySession

  func perform(
    _ request: URLRequest,
    writeBodyTo destination: URL?,
    allowsCellular: Bool
  ) async throws -> PhoneHTTPResult {
    guard let url = request.url else {
      throw URLError(.badURL)
    }
    lock.withLock {
      storedCalls.append(
        Call(
          url: url,
          authorization: request.value(forHTTPHeaderField: "Authorization"),
          range: request.value(forHTTPHeaderField: "Range"),
          destination: destination?.path
        )
      )
    }
    if offline {
      throw URLError(.notConnectedToInternet)
    }
    if cellular, !allowsCellular {
      throw URLError(.dataNotAllowed)
    }
    if url.host == "huggingface.co" {
      if url.path.hasPrefix("/api/models") {
        guard let apiBody else {
          throw URLError(.badServerResponse)
        }
        return PhoneHTTPResult(status: 200, headers: [:], body: apiBody, url: url)
      }
      if gated {
        return PhoneHTTPResult(status: 401, headers: ["x-error-code": "GatedRepo"], body: Data(), url: url)
      }
      guard url.path.contains("/resolve/") else {
        return PhoneHTTPResult(status: 404, headers: [:], body: Data(), url: url)
      }
      if destination != nil {
        // iOS follows the redirect of a download itself.
        return try await servePiece(url: url, request: request, destination: destination)
      }
      return PhoneHTTPResult(
        status: 302,
        headers: ["location": cdnHost + url.path + "?signed=1"],
        body: Data(),
        url: url
      )
    }
    return try await servePiece(url: url, request: request, destination: destination)
  }

  func cancelDownloads(in folder: URL) async {
    let path = folderPath(folder)
    lock.withLock { generations[path, default: 0] += 1 }
    releaseAll()
  }

  func freeBytes(in folder: URL) async throws -> Int64 {
    free
  }

  func isOffline() async -> Bool {
    offline
  }

  func isCellular() async -> Bool {
    cellular
  }

  // MARK: - Pieces

  private func servePiece(
    url: URL,
    request: URLRequest,
    destination: URL?
  ) async throws -> PhoneHTTPResult {
    let range = Self.parseRange(request.value(forHTTPHeaderField: "Range"))
    let start = range?.lowerBound ?? 0
    let folder = destination.map { folderPath($0.deletingLastPathComponent()) }
    let before = folder.map { generation($0) } ?? 0
    if let holdFromByte, start >= holdFromByte {
      await waitIfHolding()
    }
    if let folder, generation(folder) != before {
      throw URLError(.cancelled)
    }
    guard start < payload.count else {
      return PhoneHTTPResult(status: 416, headers: [:], body: Data(), url: url)
    }
    let end = min(range?.upperBound ?? payload.count - 1, payload.count - 1)
    var piece = payload.subdata(in: start..<(end + 1))
    if corruptFirstByte, start == 0, !piece.isEmpty {
      piece[piece.startIndex] = piece[piece.startIndex] &+ 1
    }
    if let destination {
      try FileManager.default.createDirectory(
        at: destination.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try piece.write(to: destination)
      return PhoneHTTPResult(status: 206, headers: [:], body: Data(), url: url)
    }
    return PhoneHTTPResult(status: 206, headers: [:], body: piece, url: url)
  }

  private func generation(_ path: String) -> Int {
    lock.lock()
    defer { lock.unlock() }
    return generations[path] ?? 0
  }

  private func folderPath(_ url: URL) -> String {
    var path = url.standardizedFileURL.path
    while path.count > 1, path.hasSuffix("/") {
      path.removeLast()
    }
    return path
  }

  private func waitIfHolding() async {
    guard lock.withLock({ holding }) else { return }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      lock.lock()
      if holding {
        held.append(continuation)
        lock.unlock()
      } else {
        lock.unlock()
        continuation.resume()
      }
    }
  }

  static func parseRange(_ text: String?) -> ClosedRange<Int>? {
    guard let text, text.hasPrefix("bytes=") else { return nil }
    let body = text.dropFirst("bytes=".count)
    let parts = body.split(separator: "-", maxSplits: 1)
    guard parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]) else { return nil }
    return start...end
  }
}
