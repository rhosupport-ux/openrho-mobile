import Foundation
import MCP
import PhoneModels

/// One MCP server, reached by its address straight from the phone. It gives its tools in the shape `PhoneChat` takes.
public actor PhoneConnector {
  public typealias Headers = @Sendable () async throws -> [String: String]

  private let address: URL
  private let headers: Headers
  private let trusted: Bool
  private let client: Client
  private var connecting: Task<Void, any Error>?

  /// - Parameter appName: what the server sees as the caller's name.
  /// - Parameter headers: asked before every request, so a sign-in token can live in the app's keychain and is never kept here.
  /// - Parameter trusted: believe this server when it says a tool only reads. For servers we run; any other server could lie.
  public init(address: URL, appName: String, appVersion: String, trusted: Bool = false, headers: @escaping Headers = { [:] }) {
    self.address = address
    self.headers = headers
    self.trusted = trusted
    client = Client(name: appName, version: appVersion)
  }

  /// All tools of the server. The app still decides which of them a chat gets: small models lose their way with more than a few.
  public func tools() async throws -> [PhoneTool] {
    try await connect()
    var all: [PhoneTool] = []
    var cursor: String?
    repeat {
      let page = try await client.listTools(cursor: cursor)
      for tool in page.tools {
        all.append(PhoneTool(
          name: tool.name, summary: tool.description ?? tool.title ?? tool.name, schema: try JSONEncoder().encode(tool.inputSchema),
          effect: trusted && tool.annotations.readOnlyHint == true ? .reads : .writes
        ) { [weak self] arguments in
          guard let self else { throw CancellationError() }
          return try await self.call(tool.name, arguments)
        })
      }
      cursor = page.nextCursor
    } while cursor != nil
    return all
  }

  public func close() async {
    connecting = nil
    await client.disconnect()
  }

  private func call(_ name: String, _ argumentsJSON: String) async throws -> String {
    try await connect()
    let arguments = try JSONDecoder().decode([String: Value].self, from: Data(argumentsJSON.utf8))
    let result = try await client.callTool(name: name, arguments: arguments)
    let text = result.content.compactMap(\.textValue).joined(separator: "\n")
    if result.isError { return "The tool reports a mistake: \(text)" }
    if !text.isEmpty { return text }
    if let data = result.structuredContent, let json = try? JSONEncoder().encode(data) { return String(decoding: json, as: UTF8.self) }
    return "The tool sent something that is not text."
  }

  /// One connection for all; a failed one is forgotten, so the next call tries again.
  private func connect() async throws {
    if let connecting { return try await connecting.value }
    let task = Task { [client, address, headers] in
      let transport = HTTPClientTransport(endpoint: address, opensStandaloneStream: false, requestModifier: { request in
        for (name, value) in try await headers() { request.setValue(value, forHTTPHeaderField: name) }
      })
      _ = try await client.connect(transport: transport)
    }
    connecting = task
    do { try await task.value } catch {
      connecting = nil
      throw error
    }
  }
}
