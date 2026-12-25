import Foundation

/// How freely an agent works: before every change, before the big things, or without asking.
nonisolated enum GuardMode: String, Codable, CaseIterable, Sendable {
  case ask, big, go
}

/// Where a yes holds.
nonisolated enum GuardScope: String, Codable, Sendable {
  case chat, folder, server, connector, everywhere
}

/// How far a yes goes on another computer.
nonisolated enum GuardLevel: String, Codable, Sendable {
  case look, change
}

/// What a person answers beside yes and no.
nonisolated struct GuardAnswer: Equatable, Sendable {
  var scope: GuardScope?
  var level: GuardLevel?
}

/// The big thing an agent waits for, under `guard` in a permission request's metadata.
nonisolated struct GuardQuestion: Equatable, Sendable {
  struct Finding: Equatable, Decodable, Sendable {
    var kind: String
    /// Which sentence the card says; `title` is the same in English, for a sentence this app does not know.
    var say: String
    var title: String
    var target: String?
    var count: Double?
    var undo: String?
    /// Exactly what "Always" allows.
    var allows: String
    var level: String?
    var user: String?
    var live: Bool?
  }

  var findings: [Finding]
  /// Where "Always" may hold for all of it. Empty: only once or in this chat.
  var always: [GuardScope]
  var command: String?
  var why: String?
  var folder: String
  /// When it was asked.
  var asked: Date?

  init?(_ value: OpenCodeJSONValue?) {
    struct Wire: Decodable {
      var findings: [Finding]
      var always: [String]
      var command: String?
      var why: String?
      var folder: String
      var asked: Double?
    }
    guard let value, let data = try? JSONEncoder().encode(value),
          let wire = try? JSONDecoder().decode(Wire.self, from: data), !wire.findings.isEmpty else { return nil }
    findings = wire.findings
    always = wire.always.compactMap(GuardScope.init(rawValue:))
    command = wire.command?.nonEmpty
    why = wire.why?.nonEmpty
    folder = wire.folder
    asked = wire.asked.map { Date(timeIntervalSince1970: $0 / 1000) }
  }

  var first: Finding { findings[0] }
  var server: Finding? { findings.first { $0.kind == "server" } }
  /// Added once is added: only yes and no make sense.
  var isAdding: Bool { first.say == "install.connector" }
  /// Money is asked each time: the computer keeps no yes for it, so the card offers none that lasts.
  var spends: Bool { findings.contains { $0.kind == "money" } }
  /// How far it goes on another computer unless the person says otherwise.
  var askedLevel: GuardLevel { server?.level == GuardLevel.change.rawValue ? .change : .look }

  /// Where "Always" may hold, best first. A server in use is never changed unasked.
  func scopes(level: GuardLevel) -> [GuardScope] {
    if let server, findings.count == 1 {
      return level == .look || server.live != true ? [.server] : []
    }
    return always.filter { $0 != .chat }
  }
}

extension OpenCodePermissionRequest {
  nonisolated var question: GuardQuestion? { GuardQuestion(metadata?["guard"]) }
  /// Delete, send, publish, pay, another computer: only a person's own tap allows it.
  nonisolated var isBigThing: Bool { metadata?["guard"] != nil }
}

/// A chat's choice, and whether it is the chat's own.
nonisolated struct GuardState: Equatable, Decodable, Sendable {
  struct Choice: Equatable, Decodable, Sendable {
    var mode: GuardMode
    /// When "Just go" ends by itself, in milliseconds since 1970.
    var until: Double?
  }

  var now: Choice
  var from: String

  var isOwn: Bool { from == "chat" }
  var ends: Date? { now.until.map { Date(timeIntervalSince1970: $0 / 1000) } }
}

/// One standing yes.
nonisolated struct GuardGrant: Equatable, Identifiable, Decodable, Sendable {
  var id: String
  var allows: String
  var scope: String
  var target: String?
  var folder: String?
  var sessionID: String?
}

private nonisolated struct GuardEverywherePayload: Decodable, Sendable { var state: GuardState }

nonisolated extension OpenCodeClient {
  /// nil from a computer older than the guard.
  static func requestGuardState(_ server: OpenCodeServer, sessionID: String) async throws(OpenCodeClientError) -> GuardState? {
    try await guardRead { () throws(OpenCodeClientError) in
      try await request(path: "/api/session/\(sessionID)/guard", server: server) as GuardState
    }
  }

  /// What holds for every chat without a choice of its own; nil from a computer older than the guard.
  static func requestGuardEverywhere(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> GuardState? {
    try await guardRead { () throws(OpenCodeClientError) in
      (try await request(path: "/api/guard", server: server) as GuardEverywherePayload).state
    }
  }

  static func requestSetGuardMode(_ server: OpenCodeServer, sessionID: String, mode: GuardMode) async throws(OpenCodeClientError) {
    struct Choice: Encodable { var mode: GuardMode }
    struct Body: Encodable { var choice: Choice }
    let body = try encodedBody(Body(choice: Choice(mode: mode)), describing: "choice")
    _ = try await perform(path: "/api/session/\(sessionID)/guard", method: "PUT", body: body, server: server)
  }

  static func requestGuardGrants(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> [GuardGrant] {
    let payload: DataPayload<[GuardGrant]> = try await request(path: "/api/guard/grant", server: server)
    return payload.data
  }

  static func requestRemoveGuardGrant(_ server: OpenCodeServer, id: String) async throws(OpenCodeClientError) {
    _ = try await perform(path: "/api/guard/grant/\(id)", method: "DELETE", server: server)
  }

  private static func guardRead<Value>(
    _ read: () async throws(OpenCodeClientError) -> Value
  ) async throws(OpenCodeClientError) -> Value? {
    do throws(OpenCodeClientError) { return try await read() } catch {
      // From away an older one refuses what it doesn’t know instead.
      if error.statusCode == 404 || error.refusal == "machine_scope" { return nil }
      throw error
    }
  }
}
