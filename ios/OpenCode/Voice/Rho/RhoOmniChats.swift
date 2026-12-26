// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
import Foundation

/// What Rho can do with the person's chats while they talk. The hands are the
/// delegator's own tools (`VoiceDelegatorWorkspace`); this only puts Rho's
/// words into theirs and back, so a chat is found, read and written to in one
/// place whichever voice asks. Android's `RhoOmniChats.kt` is its twin.
nonisolated enum RhoOmniChats {
  /// What this app offers when it opens a call; the room's method is `rhobear.` before the name.
  static let methods = ["chats.list", "chats.read", "chats.send", "chats.start", "chats.open", "chats.stop"]

  /// An answer may be 15 KB: older messages and chats go first, never the newest.
  static let answerLimit = 14_000

  /// Rho waits 12 seconds; he hears that it takes longer before he gives up.
  static let answerSeconds = 11

  /// Throws the tool's own reason.
  static func run(
    _ name: String, arguments: RealtimeJSON, directory: String,
    tool: @Sendable (_ name: String, _ arguments: String) async -> String
  ) async throws(OpenCodeClientError) -> String {
    func use(_ name: String, _ values: [String: String?] = [:]) async throws(OpenCodeClientError) -> RealtimeJSON {
      let given = values.compactMapValues { $0 }.mapValues { RealtimeJSON.string($0) }
      let output = await tool(name, text(.object(given)))
      guard let answer = parse(output) else { throw OpenCodeClientError(message: "No answer.") }
      if let problem = answer["error"]?.stringValue { throw OpenCodeClientError(message: problem) }
      return answer
    }
    func said(_ key: String) -> String? {
      guard let value = arguments[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
      return value
    }
    func need(_ key: String) throws(OpenCodeClientError) -> String {
      guard let value = said(key) else { throw OpenCodeClientError(message: "“\(key)” is missing.") }
      return value
    }

    switch name {
    case "chats.list":
      let rows = if let search = said("search") {
        try await use("search_sessions", ["query": search])
      } else {
        try await use("list_sessions")
      }
      return text(fit(rows.items.map(chat), dropFirst: false))
    case "chats.read":
      let read = try await use("read_session", ["session_id": try need("chat")])
      return text(fit((read["messages"]?.items ?? []).compactMap(\.stringValue).map(message), dropFirst: true))
    case "chats.send":
      let answer = try await use("send_message", ["session_id": try need("chat"), "text": try need("message")])
      // Held back by an open question, the message isn't in the chat: Rho must not say it is.
      guard answer["sent_to"] != nil else {
        throw OpenCodeClientError(message: "Not sent: the chat is waiting for an answer to its own question first.")
      }
      return text(answer)
    case "chats.start":
      var folder = directory
      if let name = said("folder") {
        folder = try await isPath(name) ? name : pick(name, from: use("list_projects").items)
      }
      let made = try await use("create_session", ["directory": folder, "text": said("message")])
      guard let id = made["created"] else { throw OpenCodeClientError(message: "The chat wasn’t created.") }
      var answer: [String: RealtimeJSON] = ["id": id, "title": made["title"] ?? .string(""), "folder": made["project"] ?? .string("")]
      if let reason = made["send_error"] ?? made["model_error"] { answer["message_not_sent"] = reason }
      return text(.object(answer))
    case "chats.stop":
      return text(try await use("interrupt_session", ["session_id": try need("chat")]))
    case "chats.open":
      _ = try await use("open_session", ["session_id": try need("chat")])
      return "{}"
    default:
      throw OpenCodeClientError(message: "Unknown request \(name).")
    }
  }

  /// The reason in an answer that is a failure, for the room to raise as one.
  static func problem(_ output: String) -> String? {
    guard let answer = parse(output) else { return output.isEmpty ? "No answer." : output }
    return answer["error"]?.stringValue
  }

  static func failure(_ message: String) -> String { text(.object(["error": .string(message)])) }

  /// What goes to Rho when a chat answered: 12 KB of the text at most.
  static func answered(chat: String, title: String, text said: String) -> String {
    var said = said
    while said.utf8.count > 12_000 { said = String(said.prefix(said.count * 9 / 10)) }
    return text(.object(["chat": .string(chat), "title": .string(title), "text": .string(said)]))
  }

  static func parse(_ output: String) -> RealtimeJSON? {
    try? JSONDecoder().decode(RealtimeJSON.self, from: Data(output.utf8))
  }

  private static func text(_ value: RealtimeJSON) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
  }

  /// A chat that waits for the person says so before anything else about it.
  private static func chat(_ row: RealtimeJSON) -> RealtimeJSON {
    let state = row["needs_input"] == .bool(true) ? "asks" : row["working"] == .bool(true) ? "working" : "finished"
    var chat: [String: RealtimeJSON] = ["id": row["id"] ?? .string(""), "title": row["title"] ?? .string(""), "state": .string(state)]
    chat["folder"] = row["project"]
    if row["on_screen"] == .bool(true) { chat["on_screen"] = .bool(true) }
    if row["unread"] == .bool(true) { chat["unread"] = .bool(true) }
    return .object(chat)
  }

  private static func message(_ line: String) -> RealtimeJSON {
    let words = line.range(of: ": ").map { String(line[$0.upperBound...]) } ?? line
    return .object(["from": .string(line.hasPrefix("user: ") ? "you" : "agent"), "text": .string(words)])
  }

  private static func fit(_ rows: [RealtimeJSON], dropFirst: Bool) -> RealtimeJSON {
    var kept = rows
    while kept.count > 1, text(.array(kept)).utf8.count > answerLimit {
      if dropFirst { kept.removeFirst() } else { kept.removeLast() }
    }
    return .array(kept)
  }

  private static func isPath(_ said: String) -> Bool {
    said.hasPrefix("/") || said.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
  }

  /// A folder said by name is one of the computer's projects.
  private static func pick(_ said: String, from projects: [RealtimeJSON]) throws(OpenCodeClientError) -> String {
    let known = projects.compactMap { project -> (name: String, directory: String)? in
      guard let name = project["name"]?.stringValue, let directory = project["directory"]?.stringValue else { return nil }
      return (name, directory)
    }
    var match = known.filter { $0.name.caseInsensitiveCompare(said) == .orderedSame }
    if match.isEmpty { match = known.filter { $0.name.localizedCaseInsensitiveContains(said) } }
    // Two of one name: which one is the person's to say, told apart by the
    // folder around each, never by a path.
    if match.count > 1 {
      let which = match.map { $0.directory.split(whereSeparator: { $0 == "/" || $0 == "\\" }).suffix(2).reversed().joined(separator: " in ") }
      throw OpenCodeClientError(message: "More than one folder is called \(said): \(which.joined(separator: ", ")).")
    }
    guard let found = match.first else {
      throw OpenCodeClientError(message: "No folder called \(said). There are: \(known.prefix(10).map(\.name).joined(separator: ", ")).")
    }
    return found.directory
  }
}

private nonisolated extension RealtimeJSON {
  var items: [RealtimeJSON] {
    if case let .array(values) = self { return values }
    return []
  }
}
