#if canImport(Network)
  import Foundation
  import Network
  import Synchronization

  /// The live way to a mail server: TLS, a certificate the iPhone trusts, made out to this very server.
  public final class SecureLine: MailLine {
    private let connection: NWConnection
    private let waiting = Mutex<CheckedContinuation<Void, any Error>?>(nil)

    public static func open(_ host: String, _ port: Int) async throws -> any MailLine {
      let line = try SecureLine(host, port)
      try await withTaskCancellationHandler { try await line.start() } onCancel: { line.close() }
      return line
    }

    private init(_ host: String, _ port: Int) throws {
      guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { throw MailError.noServer }
      connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tls)
    }

    private func start() async throws {
      let bell = DispatchWorkItem { [weak self] in self?.end(.failure(MailError.silent)) }
      DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: bell)
      defer {
        bell.cancel()
        connection.stateUpdateHandler = nil
      }
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        waiting.withLock { $0 = continuation }
        connection.stateUpdateHandler = { [weak self] state in
          switch state {
          case .ready: self?.end(.success(()))
          // Network.framework tries again by itself. That helps with a busy way, not with a certificate or a name.
          case let .waiting(error):
            let said = Self.said(error)
            if said != .silent { self?.end(.failure(said)) }
          case let .failed(error): self?.end(.failure(Self.said(error)))
          case .cancelled: self?.end(.failure(CancellationError()))
          default: break
          }
        }
        connection.start(queue: .global(qos: .userInitiated))
      }
    }

    private func end(_ result: Result<Void, any Error>) {
      let continuation = waiting.withLock { waiting in
        defer { waiting = nil }
        return waiting
      }
      continuation?.resume(with: result)
      if case .failure = result { connection.cancel() }
    }

    private static func said(_ error: NWError) -> MailError {
      switch error {
      case .dns: .noServer
      case .tls: .notSafe
      case .posix(.ENETDOWN), .posix(.ENETUNREACH): .noServer
      default: .silent
      }
    }

    public func send(_ data: Data) async throws {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        connection.send(content: data, completion: .contentProcessed { error in
          continuation.resume(with: error == nil ? .success(()) : .failure(MailError.brokeOff))
        })
      }
    }

    public func receive() async throws -> Data? {
      // A server that says nothing for a minute has forgotten us.
      let bell = DispatchWorkItem { [connection] in connection.cancel() }
      DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: bell)
      defer { bell.cancel() }
      return try await withCheckedThrowingContinuation { continuation in
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
          if let data, !data.isEmpty { continuation.resume(returning: data) }
          else if error != nil { continuation.resume(throwing: MailError.brokeOff) }
          else { continuation.resume(returning: nil) }
          _ = isComplete
        }
      }
    }

    public func close() { connection.cancel() }
  }
#endif
