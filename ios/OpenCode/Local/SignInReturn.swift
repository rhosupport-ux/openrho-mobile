import Dependencies
import Foundation
import Network

/// Where a connector’s sign-in page comes back to: an address on the iPhone itself, open only while the page is.
///
/// Servers accept an app’s own address (`openrho://`) only rarely, but this kind always (RFC 8252, section 7.3).
/// Another app could knock here too; the code it would need is proven with PKCE and `state`, which only the SDK knows.
nonisolated struct SignInReturn: Sendable {
  let address: URL
  private let listener: NWListener
  private let arrivals: AsyncStream<URL>

  init() async throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    let listener = try NWListener(using: parameters)
    let (states, state) = AsyncStream.makeStream(of: Result<UInt16, NWError>.self)
    let (arrivals, arrived) = AsyncStream.makeStream(of: String.self)
    listener.stateUpdateHandler = { [weak listener] new in
      switch new {
      case .ready: state.yield(.success(listener?.port?.rawValue ?? 0))
      case let .failed(error): state.yield(.failure(error))
      case .cancelled:
        state.finish()
        arrived.finish()
      default: break
      }
    }
    listener.newConnectionHandler = { connection in Self.answer(connection) { arrived.yield($0) } }
    listener.start(queue: DispatchQueue(label: "connector-sign-in"))
    var port: UInt16 = 0
    for await new in states {
      port = try new.get()
      break
    }
    guard port > 0, let address = URL(string: "http://127.0.0.1:\(port)/return") else { throw CancellationError() }
    self.address = address
    self.listener = listener
    self.arrivals = AsyncStream { out in
      let task = Task {
        for await query in arrivals { if let url = URL(string: address.absoluteString + "?" + query) { out.yield(url) } }
        out.finish()
      }
      out.onTermination = { _ in task.cancel() }
    }
  }

  func close() { listener.cancel() }

  /// The first answer that comes back. Throws when closed before.
  func answer() async throws -> URL {
    for await url in arrivals { return url }
    throw CancellationError()
  }

  /// Opens the page in iOS’s own sign-in sheet, and closes the sheet once the answer is here.
  func show(_ page: URL) async throws -> URL {
    @Dependency(\.webSignIn) var webSignIn
    let sheet = webSignIn
    return try await withThrowingTaskGroup(of: URL.self) { group in
      group.addTask { try await answer() }
      group.addTask {
        guard case let .returned(url) = await sheet.open(page) else { throw CancellationError() }
        return url
      }
      defer { group.cancelAll() }
      guard let url = try await group.next() else { throw CancellationError() }
      return url
    }
  }

  /// One request, one short page. Anything but the sign-in’s answer (a browser asks for icons too) gets nothing.
  private static func answer(_ connection: NWConnection, _ arrived: @escaping @Sendable (String) -> Void) {
    connection.start(queue: DispatchQueue(label: "connector-sign-in-answer"))
    connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { data, _, _, _ in
      let query = query(of: String(decoding: data ?? Data(), as: UTF8.self))
      let page = query == nil ? "" : "<!doctype html><meta name=viewport content='width=device-width'><p style='font:17px -apple-system;margin:40px'>Signed in. You can go back to OpenRho."
      let head = "HTTP/1.1 \(query == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
      connection.send(content: Data((head + page).utf8), completion: .contentProcessed { _ in
        connection.cancel()
        if let query { arrived(query) }
      })
    }
  }

  /// `code=…&state=…` out of `GET /return?code=…&state=… HTTP/1.1`.
  static func query(of request: String) -> String? {
    let line = request.prefix { !$0.isNewline }.split(separator: " ")
    guard line.count == 3, line[0] == "GET", line[1].hasPrefix("/return?") else { return nil }
    let query = String(line[1].dropFirst("/return?".count))
    let names = query.split(separator: "&").compactMap { $0.split(separator: "=").first }
    return names.contains("code") || names.contains("error") ? query : nil
  }
}
