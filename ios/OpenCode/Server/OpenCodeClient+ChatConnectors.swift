import Foundation

/// The person's connectors as one chat has them (`GET /api/experimental/chat-connectors`).
nonisolated struct ChatConnectors: Codable, Equatable, Sendable {
  var connectors: [ChatConnector] = []
  /// Above this many tokens the chat looks its tools up, and looking up costs `finding` instead.
  var most = 0
  var finding = 0
}

/// One connector a Chat chat can turn on.
nonisolated struct ChatConnector: Codable, Equatable, Sendable, Identifiable {
  /// The connector's name on the computer, which a switch sends.
  var server: String
  var name: String
  /// What it does, in the computer's words.
  var `does`: String?
  var connected = false
  var on = false
  /// What it adds to every answer, in tokens.
  var tokens = 0

  var id: String { server }
}

/// What the connectors that are on add to every answer, in tokens.
nonisolated func costOf(_ chat: ChatConnectors) -> Int {
  let sum = chat.connectors.reduce(0) { $0 + ($1.on && $1.connected ? $1.tokens : 0) }
  return sum > chat.most ? chat.finding : sum
}

/// The same list with one connector turned on or off, shown before the computer has answered.
nonisolated func turned(_ chat: ChatConnectors, server: String, on: Bool) -> ChatConnectors {
  var next = chat
  next.connectors = chat.connectors.map { item in
    guard item.server == server else { return item }
    var copy = item
    copy.on = on
    return copy
  }
  return next
}

/// A number a person takes in at once: 293 is about 290, 1,239 about 1,200.
nonisolated func about(_ tokens: Int) -> Int {
  let step = tokens >= 1000 ? 100 : 10
  return max(step, Int((Double(tokens) / Double(step)).rounded()) * step)
}

nonisolated extension OpenCodeClientError {
  /// A computer that doesn't have the chat-connectors routes: the + menu leaves Connectors out.
  static let chatConnectorsUnsupported = Self(
    message: "This computer doesn’t have chat connectors. Update OpenRho on it.",
    isUnsupported: true
  )
}

nonisolated extension OpenCodeClient {
  /// A Chat chat's connectors, or a new chat's when `sessionID` is nil.
  @concurrent
  static func requestChatConnectors(
    _ server: OpenCodeServer,
    directory: String?,
    sessionID: String?
  ) async throws(OpenCodeClientError) -> ChatConnectors {
    struct Payload: Decodable, Sendable {
      struct Item: Decodable, Sendable {
        var server: String
        var name: String
        var `does`: String?
        var connected: Bool?
        var on: Bool?
        var tokens: Int?
      }
      var connectors: [Item]
      var most: Int?
      var finding: Int?
    }
    var query = locationQuery(directory)
    if let sessionID { query.append(URLQueryItem(name: "sessionID", value: sessionID)) }
    let payload: DataPayload<Payload> = try await request(
      path: "/api/experimental/chat-connectors",
      query: query,
      timeout: 20,
      server: server
    )
    return ChatConnectors(
      connectors: payload.data.connectors.map {
        ChatConnector(
          server: $0.server,
          name: $0.name,
          does: $0.does,
          connected: $0.connected ?? false,
          on: $0.on ?? false,
          tokens: $0.tokens ?? 0
        )
      },
      most: payload.data.most ?? 0,
      finding: payload.data.finding ?? 0
    )
  }

  /// Turns one connector on or off in one Chat chat.
  @concurrent
  static func requestSetChatConnector(
    _ server: OpenCodeServer,
    directory: String?,
    sessionID: String,
    serverName: String,
    on: Bool
  ) async throws(OpenCodeClientError) -> Void {
    struct Body: Encodable {
      var sessionID: String
      var server: String
      var on: Bool
    }
    _ = try await perform(
      path: "/api/experimental/chat-connectors",
      query: locationQuery(directory),
      method: "POST",
      body: encodedBody(Body(sessionID: sessionID, server: serverName, on: on)),
      timeout: 20,
      idempotency: .idempotent,
      server: server
    )
  }
}
