import Foundation
import MCP
import PhoneModels
import Synchronization

/// A tool as its server describes it. The app keeps these, so a chat starts without asking any server.
public struct PhoneConnectorTool: Codable, Hashable, Sendable, Identifiable {
  public var id: String { name }
  public var name: String
  public var summary: String
  public var schema: Data
  /// The server says this tool changes nothing. Only believed of servers we run.
  public var onlyReads: Bool

  public init(name: String, summary: String, schema: Data, onlyReads: Bool) {
    self.name = name
    self.summary = summary
    self.schema = schema
    self.onlyReads = onlyReads
  }
}

/// How the person signs in to a server that asks for it. The SDK does the work; the app only shows the page.
public struct PhoneSignIn: Sendable {
  /// Shows the page and gives back the address it ended at, which starts with `returnsTo`. Throws `CancellationError` when the person closes it.
  public typealias Page = @Sendable (_ page: URL, _ returnsTo: URL) async throws -> URL

  let keptAs: String
  let returnsTo: URL
  let page: Page?

  /// - Parameters:
  ///   - keptAs: the name the sign-in is kept under in the keychain, one for each connector.
  ///   - returnsTo: https, or http on the phone itself.
  ///   - page: nil in a chat: a sign-in page never opens in the middle of an answer.
  public init(keptAs: String, returnsTo: URL = URL(string: "http://127.0.0.1/")!, page: Page?) {
    self.keptAs = keptAs
    self.returnsTo = returnsTo
    self.page = page
  }
}

public enum PhoneConnectorError: Error, Equatable {
  /// The server wants a sign-in, and nobody was asked for one.
  case signInNeeded
  /// The person closed the sign-in page.
  case signInClosed
  /// The server wants something our sign-in can’t give, mostly a key from its maker.
  case keyNeeded
  case noAnswer
  /// Something answered that isn’t a connector.
  case notAConnector
}

/// One MCP server, reached by its address straight from the phone. It gives its tools in the shape `PhoneChat` takes.
public actor PhoneConnector {
  public typealias Headers = @Sendable () async throws -> [String: String]

  private let address: URL
  private let appName: String
  private let headers: Headers
  private let signIn: PhoneSignIn?
  private let trusted: Bool
  private let client: Client
  private var connecting: Task<Void, any Error>?

  /// - Parameter appName: what the server sees as the caller's name.
  /// - Parameter signIn: for servers with a sign-in of their own. Leave it out when `headers` brings a key.
  /// - Parameter headers: asked before every request, so a key can live in the app's keychain and is never kept here.
  /// - Parameter trusted: believe this server when it says a tool only reads. For servers we run; any other server could lie.
  public init(
    address: URL, appName: String, appVersion: String, trusted: Bool = false, signIn: PhoneSignIn? = nil, headers: @escaping Headers = { [:] }
  ) {
    self.address = address
    self.appName = appName
    self.headers = headers
    self.signIn = signIn
    self.trusted = trusted
    client = Client(name: appName, version: appVersion)
  }

  /// All tools of the server. The app still decides which of them a chat gets: small models lose their way with more than a few.
  public func list() async throws -> [PhoneConnectorTool] {
    try await connect()
    var all: [PhoneConnectorTool] = []
    var cursor: String?
    repeat {
      let page = try await client.listTools(cursor: cursor)
      for tool in page.tools {
        all.append(PhoneConnectorTool(
          name: tool.name, summary: tool.description ?? tool.title ?? tool.name, schema: try JSONEncoder().encode(tool.inputSchema),
          onlyReads: tool.annotations.readOnlyHint == true
        ))
      }
      cursor = page.nextCursor
    } while cursor != nil
    return all
  }

  /// A listed tool for a chat. The server is first asked when the model uses it.
  /// - Parameter name: what the model calls it, when two connectors have a tool of the same name.
  public nonisolated func tool(_ tool: PhoneConnectorTool, as name: String? = nil) -> PhoneTool {
    PhoneTool(name: name ?? tool.name, summary: tool.summary, schema: tool.schema, effect: trusted && tool.onlyReads ? .reads : .writes) { arguments in
      try await self.call(tool.name, arguments)
    }
  }

  public func tools() async throws -> [PhoneTool] { try await list().map { tool($0) } }

  public func close() async {
    connecting = nil
    await client.disconnect()
  }

  private func call(_ name: String, _ argumentsJSON: String) async throws -> String {
    do { try await connect() } catch PhoneConnectorError.signInNeeded {
      return "This connector needs a new sign-in. Tell the person to sign in again in Settings, Models on this iPhone, Connectors."
    }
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
    let door = signIn.map(Door.init)
    let task = Task { [client, address, headers, appName] in
      let transport = HTTPClientTransport(endpoint: address, opensStandaloneStream: false, authorizer: door?.authorizer(appName), requestModifier: { request in
        for (name, value) in try await headers() { request.setValue(value, forHTTPHeaderField: name) }
      })
      _ = try await client.connect(transport: transport)
    }
    connecting = task
    do { try await task.value } catch {
      connecting = nil
      throw Self.plain(error, door)
    }
  }

  private static func plain(_ error: any Error, _ door: Door?) -> any Error {
    if let refused = door?.refused { return refused }
    var cause = error
    while case let MCPError.transportError(inner) = cause { cause = inner }
    if cause is CancellationError { return cause }
    if cause is OAuthAuthorizationError { return PhoneConnectorError.keyNeeded }
    if let failure = cause as? URLError { return failure.code == .cancelled ? CancellationError() : PhoneConnectorError.noAnswer }
    return PhoneConnectorError.notAConnector
  }
}

/// Lets the SDK's sign-in through to the app's page, and remembers why it didn’t get further.
private final class Door: OAuthAuthorizationDelegate {
  private let signIn: PhoneSignIn
  private let why = Mutex<PhoneConnectorError?>(nil)
  var refused: PhoneConnectorError? { why.withLock { $0 } }

  init(_ signIn: PhoneSignIn) { self.signIn = signIn }

  func authorizer(_ appName: String) -> OAuthAuthorizer {
    // Without a page only a kept sign-in is renewed; the app doesn’t register with the server for nothing.
    var configuration = OAuthConfiguration.authorizationCode(
      authentication: signIn.page == nil ? .publicClient(clientID: "") : .dynamicRegistration, redirectURI: signIn.returnsTo, delegate: self
    )
    configuration.clientName = appName
    #if canImport(Security)
      return OAuthAuthorizer(configuration: configuration, tokenStorage: KeychainOAuthTokenStorage(service: signIn.keptAs))
    #else
      return OAuthAuthorizer(configuration: configuration)
    #endif
  }

  func presentAuthorizationURL(_ url: URL, redirectURI: URL) async throws -> URL {
    guard let page = signIn.page else {
      why.withLock { $0 = .signInNeeded }
      throw PhoneConnectorError.signInNeeded
    }
    do { return try await page(url, redirectURI) } catch {
      why.withLock { $0 = .signInClosed }
      throw error
    }
  }
}
