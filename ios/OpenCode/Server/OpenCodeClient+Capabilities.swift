import Foundation

/// An MCP server from `GET /api/mcp` and its connection status.
nonisolated struct OpenCodeMCPServer: Equatable, Identifiable, Sendable {
  enum Status: Equatable, Sendable {
    case connected
    case pending
    case disabled
    case failed(String)
    case needsAuth(String)
    case unknown(String)
  }

  /// What agents may do with it. `reads` holds until the person chooses.
  enum May: String, CaseIterable, Sendable {
    case allow, ask, never, reads
  }

  var name: String
  var status: Status
  var integrationID: String?
  /// Nil on a computer that doesn't offer the choice.
  var may: May? = nil

  var id: String { name }
}

/// A sign-in the server holds for a provider (`GET /api/integration`),
/// such as an OAuth subscription or an API key.
nonisolated struct OpenCodeAccount: Equatable, Identifiable, Sendable {
  enum Method: String, Equatable, Sendable {
    case oauth, key, external, environment
  }

  var integrationID: String
  var provider: String
  /// The credential's label (a Console workspace, or “default”), or the
  /// environment variable's name.
  var label: String
  var method: Method
  /// The computer's own ID for a saved credential: what the key door picks
  /// between, and never the credential itself.
  var credentialID: String? = nil

  var id: String { credentialID ?? "\(integrationID)|\(method.rawValue)|\(label)" }
}

/// A provider the computer can connect (`GET /api/integration`): its ways to
/// connect and the sign-ins it already holds.
nonisolated struct OpenCodeIntegration: Equatable, Identifiable, Sendable {
  struct Method: Equatable, Sendable {
    var id: String?
    var type: String
    var label: String?

    var isKey: Bool { type == "key" }
  }

  var id: String
  var name: String
  var methods: [Method]
  var accounts: [OpenCodeAccount]
  /// The credential in use, when the computer names one.
  var activeCredentialID: String?

  var offersKey: Bool { methods.contains { $0.isKey } }
}

/// A sign-in attempt from `POST /api/integration/{id}/connect/oauth`: open
/// `url`; in `code` mode the page shows a code to paste back.
nonisolated struct OpenCodeOAuthAttempt: Equatable, Sendable {
  enum Mode: String, Equatable, Sendable { case auto, code }
  var attemptID: String
  var url: URL
  var instructions: String
  var mode: Mode
}

nonisolated enum OpenCodeOAuthStatus: Equatable, Sendable {
  case pending, complete, expired
  case failed(String)
}

/// What the server can do beyond sessions: its MCP servers, skills, and
/// provider sign-ins, read once for the server's own location.
nonisolated struct OpenCodeServerCapabilities: Equatable, Sendable {
  var location: String?
  var mcpServers: [OpenCodeMCPServer]
  var skills: [OpenCodeAutocompleteSkill]
  var accounts: [OpenCodeAccount]
}

nonisolated extension OpenCodeClient {
  struct LocatedPayload<Value: Decodable & Sendable>: Decodable, Sendable {
    struct Location: Decodable, Sendable { var directory: String? }
    var location: Location?
    var data: Value
  }

  struct MCPServerPayload: Decodable, Sendable {
    struct Status: Decodable, Sendable {
      var status: String
      var error: String?
    }
    var name: String
    var status: Status
    var integrationID: String?
    var may: String?

    var server: OpenCodeMCPServer {
      let error = status.error ?? ""
      let mapped: OpenCodeMCPServer.Status = switch status.status {
      case "connected": .connected
      case "pending": .pending
      case "disabled": .disabled
      case "failed": .failed(error)
      case "needs_auth": .needsAuth(error)
      default: .unknown(status.status)
      }
      return OpenCodeMCPServer(name: name, status: mapped, integrationID: integrationID, may: may.flatMap(OpenCodeMCPServer.May.init))
    }
  }

  struct IntegrationPayload: Decodable, Sendable {
    struct Connection: Decodable, Sendable {
      /// The computer's ID for this credential.
      var id: String?
      var type: String
      var label: String?
      var method: String?
      var name: String?
    }
    struct MethodPayload: Decodable, Sendable {
      var id: String?
      var type: String
      var label: String?
    }
    var id: String
    var name: String
    /// Missing on a computer from before ways to connect were listed.
    var methods: [MethodPayload]?
    var connections: [Connection]
    /// The computer lists the credential in use first.
    var activeCredentialID: String? { connections.first { $0.type == "credential" }?.id }

    var accounts: [OpenCodeAccount] {
      connections.compactMap { connection in
        switch connection.type {
        case "credential":
          guard let method = connection.method.flatMap(OpenCodeAccount.Method.init(rawValue:)) else { return nil }
          return OpenCodeAccount(
            integrationID: id, provider: name, label: connection.label ?? "",
            method: method, credentialID: connection.id
          )
        case "env":
          return OpenCodeAccount(integrationID: id, provider: name, label: connection.name ?? "", method: .environment)
        default:
          return nil
        }
      }
    }

    var integration: OpenCodeIntegration {
      OpenCodeIntegration(
        id: id,
        name: name,
        methods: (methods ?? []).map {
          OpenCodeIntegration.Method(id: $0.id, type: $0.type, label: $0.label)
        },
        accounts: accounts,
        activeCredentialID: activeCredentialID
      )
    }
  }

  struct OAuthMethodPayload: Decodable, Sendable {
    var id: String?
    var type: String
  }

  struct IntegrationMethodsPayload: Decodable, Sendable {
    var methods: [OAuthMethodPayload]
  }

  struct OAuthAttemptPayload: Decodable, Sendable {
    var attemptID: String
    var url: String
    var instructions: String
    var mode: String
  }

  struct OAuthStatusPayload: Decodable, Sendable {
    var status: String
    var message: String?
  }

  /// Starts the integration's first OAuth method (`GET /api/integration/{id}`
  /// for its methods, then `POST …/connect/oauth`).
  @concurrent
  static func requestStartIntegrationOAuth(
    _ server: OpenCodeServer,
    integrationID: String
  ) async throws(OpenCodeClientError) -> OpenCodeOAuthAttempt {
    let id = pathComponent(integrationID)
    let info: DataPayload<IntegrationMethodsPayload> = try await request(path: "/api/integration/\(id)", timeout: 20, server: server)
    guard let methodID = info.data.methods.first(where: { $0.type == "oauth" })?.id else {
      throw OpenCodeClientError(message: "This integration has no sign-in method.")
    }
    struct Body: Encodable { var methodID: String }
    let payload: DataPayload<OAuthAttemptPayload> = try await request(
      path: "/api/integration/\(id)/connect/oauth",
      method: "POST",
      body: encodedBody(Body(methodID: methodID)),
      timeout: 30,
      idempotency: .unsafe,
      server: server
    )
    guard let url = URL(string: payload.data.url), url.scheme == "https" || url.scheme == "http" else {
      throw OpenCodeClientError(message: "The sign-in page address isn’t valid.")
    }
    return OpenCodeOAuthAttempt(
      attemptID: payload.data.attemptID,
      url: url,
      instructions: payload.data.instructions,
      mode: OpenCodeOAuthAttempt.Mode(rawValue: payload.data.mode) ?? .auto
    )
  }

  @concurrent
  static func requestIntegrationOAuthStatus(
    _ server: OpenCodeServer,
    integrationID: String,
    attemptID: String
  ) async throws(OpenCodeClientError) -> OpenCodeOAuthStatus {
    let payload: DataPayload<OAuthStatusPayload> = try await request(
      path: "/api/integration/\(pathComponent(integrationID))/connect/oauth/\(pathComponent(attemptID))",
      timeout: 15,
      server: server
    )
    return switch payload.data.status {
    case "complete": .complete
    case "expired": .expired
    case "failed": .failed(payload.data.message ?? "")
    default: .pending
    }
  }

  @concurrent
  static func requestCompleteIntegrationOAuth(
    _ server: OpenCodeServer,
    integrationID: String,
    attemptID: String,
    code: String
  ) async throws(OpenCodeClientError) {
    struct Body: Encodable { var code: String }
    _ = try await perform(
      path: "/api/integration/\(pathComponent(integrationID))/connect/oauth/\(pathComponent(attemptID))/complete",
      method: "POST",
      body: encodedBody(Body(code: code)),
      timeout: 30,
      idempotency: .unsafe,
      server: server
    )
  }

  @concurrent
  static func requestCancelIntegrationOAuth(
    _ server: OpenCodeServer,
    integrationID: String,
    attemptID: String
  ) async throws(OpenCodeClientError) {
    _ = try await perform(
      path: "/api/integration/\(pathComponent(integrationID))/connect/oauth/\(pathComponent(attemptID))",
      method: "DELETE",
      timeout: 15,
      server: server
    )
  }

  static func pathComponent(_ value: String) -> String {
    value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? value
  }

  /// Every provider the computer can connect and the sign-ins it holds
  /// (`GET /api/integration`). No `location`: one answer per computer.
  @concurrent
  static func requestIntegrations(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> [OpenCodeIntegration] {
    let payload: LocatedPayload<[IntegrationPayload]> = try await request(
      path: "/api/integration", timeout: 20, server: server
    )
    return payload.data.map(\.integration)
  }

  /// Saves an API key on the computer (`POST /api/integration/{id}/connect/key`).
  @concurrent
  static func requestConnectIntegrationKey(
    _ server: OpenCodeServer,
    integrationID: String,
    key: String
  ) async throws(OpenCodeClientError) {
    struct Body: Encodable { var key: String }
    _ = try await perform(
      path: "/api/integration/\(pathComponent(integrationID))/connect/key",
      method: "POST",
      body: encodedBody(Body(key: key)),
      timeout: 30,
      idempotency: .unsafe,
      server: server
    )
  }

  /// Makes one saved credential the one in use
  /// (`POST /api/credential/{id}/activate`).
  @concurrent
  static func requestActivateIntegrationCredential(
    _ server: OpenCodeServer,
    credentialID: String
  ) async throws(OpenCodeClientError) {
    _ = try await perform(
      path: "/api/credential/\(pathComponent(credentialID))/activate",
      method: "POST",
      timeout: 15,
      idempotency: .idempotent,
      server: server
    )
  }

  /// The server's MCP servers and their connection status (`GET /api/mcp`).
  @concurrent
  static func requestMCPServers(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> [OpenCodeMCPServer] {
    let payload: LocatedPayload<[MCPServerPayload]> = try await request(path: "/api/mcp", timeout: 20, server: server)
    return payload.data.map(\.server)
  }

  /// No `location`: the server answers for its own working directory, one
  /// location whatever the person has open, so this never fans out.
  @concurrent
  static func requestServerCapabilities(
    _ server: OpenCodeServer
  ) async throws(OpenCodeClientError) -> OpenCodeServerCapabilities {
    async let mcp: LocatedPayload<[MCPServerPayload]> = request(path: "/api/mcp", timeout: 20, server: server)
    async let skills: LocatedPayload<[OpenCodeAutocompleteSkill]> = request(path: "/api/skill", timeout: 20, server: server)
    async let integrations: LocatedPayload<[IntegrationPayload]> = request(path: "/api/integration", timeout: 20, server: server)
    do {
      let (mcpPayload, skillPayload, integrationPayload) = try await (mcp, skills, integrations)
      return OpenCodeServerCapabilities(
        location: mcpPayload.location?.directory,
        mcpServers: mcpPayload.data.map(\.server),
        skills: skillPayload.data.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
        accounts: integrationPayload.data.flatMap(\.accounts)
      )
    } catch let error as OpenCodeClientError {
      throw error
    } catch {
      throw OpenCodeClientError(message: "Couldn’t load server capabilities")
    }
  }

  /// `POST /api/experimental/mcp/{server}/connect` or `/disconnect`.
  @concurrent
  static func requestSetMCPConnected(
    _ server: OpenCodeServer,
    name: String,
    connected: Bool
  ) async throws(OpenCodeClientError) {
    _ = try await perform(
      path: "/api/experimental/mcp/\(pathComponent(name))/\(connected ? "connect" : "disconnect")",
      method: "POST",
      timeout: 30,
      idempotency: mcpConnectionIdempotency(connected: connected),
      server: server
    )
  }

  /// Connect stops then starts the MCP server, so a repeat after a lost answer
  /// restarts it again: retried only when provably unsent. Disconnect stops a
  /// server that may already be stopped and sets it Off, the same either way.
  static func mcpConnectionIdempotency(connected: Bool) -> RequestIdempotency {
    connected ? .unsafe : .idempotent
  }

  /// `PUT /api/experimental/mcp/{server}/may`: `{"may": "allow" | "ask" | "never"}`, 204.
  @concurrent
  static func requestSetConnectorMay(
    _ server: OpenCodeServer,
    name: String,
    may: OpenCodeMCPServer.May
  ) async throws(OpenCodeClientError) {
    struct Body: Encodable { var may: String }
    _ = try await perform(
      path: "/api/experimental/mcp/\(pathComponent(name))/may",
      method: "PUT",
      body: encodedBody(Body(may: may.rawValue)),
      timeout: 30,
      server: server
    )
  }

  /// `POST /api/experimental/skill/{id}/turn`: `{"on": …}`, 204, and 404 when
  /// the skill is gone. The id is one path part.
  @concurrent
  static func requestSetSkillEnabled(
    _ server: OpenCodeServer,
    id: String,
    on: Bool
  ) async throws(OpenCodeClientError) {
    struct Body: Encodable { var on: Bool }
    _ = try await perform(
      path: "/api/experimental/skill/\(pathComponent(id))/turn",
      method: "POST",
      body: encodedBody(Body(on: on)),
      timeout: 30,
      idempotency: .idempotent,
      server: server
    )
  }
}
