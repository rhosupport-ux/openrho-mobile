import Foundation
import Network

/// The real downloader.
///
/// Pieces are background download tasks, so a piece that finished is still there after iOS ended the app.
/// Make one when the app starts and keep it while the app runs. When the system wakes the app for a
/// background session, make one again and hand the system's completion handler to `handleBackgroundEvents`.
public final class PhoneLibraryLiveSession: NSObject, PhoneLibrarySession, URLSessionDownloadDelegate, @unchecked Sendable {
  /// One background session for pieces fetched only on Wi-Fi.
  public static let wifiIdentifier = "phonelibrary.downloads.wifi"
  /// One background session for pieces that may also use the phone network.
  public static let anyIdentifier = "phonelibrary.downloads.any"

  private let lock = NSLock()
  private var dataSession: URLSession!
  private var wifiSession: URLSession!
  private var anySession: URLSession!
  /// By session and number: both sessions count their downloads from one.
  private var downloads: [String: Download] = [:]
  private let folder: URL
  private let monitor = NWPathMonitor()
  private let callbacks: OperationQueue = {
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    return queue
  }()
  private var backgroundCompletion: (() -> Void)?

  /// One download somebody in this process waits for. After the app was ended there is no entry until the library
  /// asks for the piece again: the file is moved by the name kept in the task itself.
  private final class Download {
    let continuation: CheckedContinuation<PhoneHTTPResult, any Error>
    var moveFailure: (any Error)?

    init(continuation: CheckedContinuation<PhoneHTTPResult, any Error>) {
      self.continuation = continuation
    }
  }

  /// A task delegate that refuses to follow a redirect, so the answer keeps its 302 and its Location.
  private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession,
      task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest
    ) async -> URLRequest? {
      nil
    }
  }

  /// - Parameter folder: the models folder, the same one the library gets.
  public init(folder: URL) {
    self.folder = folder
    super.init()
    monitor.start(queue: DispatchQueue(label: "phonelibrary.network"))
    let dataConfiguration = URLSessionConfiguration.ephemeral
    dataConfiguration.waitsForConnectivity = false
    dataSession = URLSession(configuration: dataConfiguration)
    let wifiConfiguration = URLSessionConfiguration.background(withIdentifier: Self.wifiIdentifier)
    wifiConfiguration.allowsCellularAccess = false
    wifiConfiguration.isDiscretionary = false
    wifiConfiguration.sessionSendsLaunchEvents = true
    wifiSession = URLSession(configuration: wifiConfiguration, delegate: self, delegateQueue: callbacks)
    let anyConfiguration = URLSessionConfiguration.background(withIdentifier: Self.anyIdentifier)
    anyConfiguration.allowsCellularAccess = true
    anyConfiguration.isDiscretionary = false
    anyConfiguration.sessionSendsLaunchEvents = true
    anySession = URLSession(configuration: anyConfiguration, delegate: self, delegateQueue: callbacks)
  }

  /// Stops both background sessions and lets go of them. Call it when the app is really done with downloads.
  public func shutdown() {
    monitor.cancel()
    wifiSession.invalidateAndCancel()
    anySession.invalidateAndCancel()
    dataSession.invalidateAndCancel()
  }

  // MARK: - PhoneLibrarySession

  public func perform(
    _ request: URLRequest,
    writeBodyTo destination: URL?,
    allowsCellular: Bool
  ) async throws -> PhoneHTTPResult {
    if let destination {
      return try await startDownload(request, destination: destination, allowsCellular: allowsCellular)
    }
    let (data, response) = try await dataSession.data(for: request, delegate: RefuseRedirects())
    guard let http = response as? HTTPURLResponse else {
      throw URLError(.badServerResponse)
    }
    guard let url = http.url ?? request.url else {
      throw URLError(.badURL)
    }
    var headers: [String: String] = [:]
    for (name, value) in http.allHeaderFields {
      headers[String(describing: name)] = String(describing: value)
    }
    return PhoneHTTPResult(status: http.statusCode, headers: headers, body: data, url: url)
  }

  /// Cancels the downloads that are writing into this folder right now, and into every sub-folder of it. Finished
  /// pieces stay on disk. Every task is named by its path from the models folder, which starts with the part
  /// folder's name, so pieces of a model of several files are stopped too.
  public func cancelDownloads(in folder: URL) async {
    // Asked of iOS, not of our own list: an earlier run of the app may have started some of them.
    let relative = Self.relativePath(of: folder, in: self.folder)
    let prefix = relative.map { $0.isEmpty ? "" : $0 + "/" } ?? (folder.lastPathComponent + "/")
    for session in [wifiSession!, anySession!] {
      for task in await session.allTasks where task.taskDescription?.hasPrefix(prefix) == true {
        task.cancel()
      }
    }
  }

  public func freeBytes(in folder: URL) async throws -> Int64 {
    let manager = FileManager.default
    var probe = folder
    while !manager.fileExists(atPath: probe.path), probe.pathComponents.count > 1 {
      probe = probe.deletingLastPathComponent()
    }
    let values = try probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
    if let important = values.volumeAvailableCapacityForImportantUsage {
      return important
    }
    if let plain = values.volumeAvailableCapacity {
      return Int64(plain)
    }
    return 0
  }

  public func isOffline() async -> Bool {
    monitor.currentPath.status == .unsatisfied
  }

  /// The Wi-Fi-only session keeps the promise in any case; this only lets the page say so at once.
  public func isCellular() async -> Bool {
    let path = monitor.currentPath
    return path.status == .satisfied && path.usesInterfaceType(.cellular)
  }

  // MARK: - Background events

  /// The app calls this from `application(_:handleEventsForBackgroundURLSession:completionHandler:)`.
  /// The handler is called on the session's own queue, so the app hops to the main thread itself.
  public func handleBackgroundEvents(completion: @escaping () -> Void) {
    lock.lock()
    let previous = backgroundCompletion
    backgroundCompletion = completion
    lock.unlock()
    previous?()
  }

  public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    lock.lock()
    let completion = backgroundCompletion
    backgroundCompletion = nil
    lock.unlock()
    completion?()
  }

  // MARK: - Downloads

  private func startDownload(
    _ request: URLRequest,
    destination: URL,
    allowsCellular: Bool
  ) async throws -> PhoneHTTPResult {
    let session = allowsCellular ? anySession! : wifiSession!
    // Path from the models folder, not the whole path: iOS may move the app's folders between two runs. It starts
    // with the part folder's name, so a piece in a sub-folder (a model of several files) is found again by
    // `cancelDownloads(in:)` and moved to the right place when it finishes.
    let name = Self.relativePath(of: destination, in: folder).flatMap { $0.isEmpty ? nil : $0 }
      ?? "\(destination.deletingLastPathComponent().lastPathComponent)/\(destination.lastPathComponent)"
    let stopped = Flag()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PhoneHTTPResult, any Error>) in
        // The answer comes on the same one-at-a-time queue as the callbacks, so a download found here has not
        // reported its end yet.
        session.getAllTasks { tasks in
          if stopped.isSet {
            continuation.resume(throwing: CancellationError())
            return
          }
          // An earlier run of the app asked for this piece and iOS went on with it.
          let known = tasks.first {
            $0.taskDescription == name && $0.state != .canceling && $0.state != .completed
          } as? URLSessionDownloadTask
          let task = known ?? session.downloadTask(with: request)
          task.taskDescription = name
          self.lock.lock()
          self.downloads[Self.key(session, task)] = Download(continuation: continuation)
          self.lock.unlock()
          stopped.whenSet { task.cancel() }
          task.resume()
        }
      }
    } onCancel: {
      stopped.set()
    }
  }

  private static func key(_ session: URLSession, _ task: URLSessionTask) -> String {
    "\(session.configuration.identifier ?? "")#\(task.taskIdentifier)"
  }

  /// A file's path inside the models folder, or nil when it lies outside it. Empty for the folder itself.
  private static func relativePath(of url: URL, in folder: URL) -> String? {
    var base = folder.standardizedFileURL.path
    while base.count > 1, base.hasSuffix("/") {
      base.removeLast()
    }
    var path = url.standardizedFileURL.path
    while path.count > 1, path.hasSuffix("/") {
      path.removeLast()
    }
    if path == base { return "" }
    guard path.hasPrefix(base + "/") else { return nil }
    return String(path.dropFirst(base.count + 1))
  }

  /// Set once, from anywhere; what waits for it runs once.
  private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    private var action: (() -> Void)?

    var isSet: Bool { lock.withLock { value } }

    func set() {
      let action = lock.withLock { () -> (() -> Void)? in
        value = true
        defer { self.action = nil }
        return self.action
      }
      action?()
    }

    func whenSet(_ action: @escaping () -> Void) {
      let now = lock.withLock { () -> Bool in
        if !value { self.action = action }
        return value
      }
      if now { action() }
    }
  }

  public func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    // A refusal has a body too; it is not a piece.
    guard let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status == 200 || status == 206,
      let name = downloadTask.taskDescription, !name.isEmpty
    else { return }
    let destination = folder.appendingPathComponent(name)
    let manager = FileManager.default
    do {
      // No folder means the model was deleted meanwhile; the piece is not wanted any more.
      if manager.fileExists(atPath: destination.path) {
        try manager.removeItem(at: destination)
      }
      try manager.moveItem(at: location, to: destination)
    } catch {
      lock.lock()
      downloads[Self.key(session, downloadTask)]?.moveFailure = error
      lock.unlock()
    }
  }

  public func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: (any Error)?
  ) {
    lock.lock()
    let download = downloads.removeValue(forKey: Self.key(session, task))
    lock.unlock()
    guard let download else { return }
    if let error {
      download.continuation.resume(throwing: error)
      return
    }
    if let moveFailure = download.moveFailure {
      download.continuation.resume(throwing: moveFailure)
      return
    }
    guard let http = task.response as? HTTPURLResponse else {
      download.continuation.resume(throwing: URLError(.badServerResponse))
      return
    }
    var headers: [String: String] = [:]
    for (name, value) in http.allHeaderFields {
      headers[String(describing: name)] = String(describing: value)
    }
    let url = http.url ?? folder
    download.continuation.resume(
      returning: PhoneHTTPResult(status: http.statusCode, headers: headers, body: Data(), url: url)
    )
  }
}
