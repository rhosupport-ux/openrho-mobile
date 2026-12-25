import Foundation

/// What one push notification shows, before any iOS type is involved: a
/// title, one line, and the kind the hidden words name. Android's `PushShown`
/// without its buttons, rows or code columns.
nonisolated struct PushShown: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case permission, question, finished, failed, other
  }

  var kind: Kind
  var title: String
  var body: String

  static let placeholderTitle = "OpenRho"
  static let placeholderBody = "New activity"
  /// What a message older than its clear says instead of the old question.
  static let alreadyAnswered = "Already answered"

  /// Nil for a message that shows nothing: a clear.
  static func from(_ message: PushMessage) -> PushShown? {
    guard message.type != "clear" else { return nil }
    let title = message.title.flatMap(\.nonBlank) ?? placeholderTitle
    if message.version == 1 {
      if let permission = message.permission { return permissionShown(title, permission) }
      if let form = message.form { return questionShown(title, form, message.body) }
      if let turn = message.turn, let shown = turnShown(title, turn) { return shown }
    }
    guard let body = message.body.flatMap(\.nonBlank) else {
      return PushShown(kind: .other, title: title, body: placeholderBody)
    }
    let kind: Kind = switch message.version == 1 ? message.agent?.reason : nil {
    case "permission": .permission
    case "question": .question
    case nil where message.terminal != nil: .question
    default: .other
    }
    return PushShown(kind: kind, title: title, body: body)
  }

  /// What a locked phone that hides notification words shows instead.
  var hiddenBody: String {
    switch kind {
    case .permission: "Needs permission"
    case .question: "Has a question"
    case .finished: "Finished"
    case .failed: "Failed"
    case .other: Self.placeholderBody
    }
  }

  private static func permissionShown(_ title: String, _ permission: PushMessage.Permission) -> PushShown {
    let anything = permission.resources == ["*"]
    let count = anything ? 1 : permission.resourceCount ?? max(permission.resources.count, 1)
    let summary: String
    switch permission.action {
    case nil:
      summary = "Needs permission"
    case "shell":
      summary = count == 1 ? "Wants to run a command" : "Wants to run \(count) commands"
    case "edit":
      summary = count == 1 ? "Wants to edit a file" : "Wants to edit \(count) files"
    case "read":
      summary = count == 1 ? "Wants to read a file" : "Wants to read \(count) files"
    case "webfetch":
      summary = "Wants to fetch a page"
    case "websearch":
      summary = "Wants to search the web"
    case "external_directory":
      summary = "Wants to use a folder outside the project"
    case let action?:
      summary = "Wants to use \(action)"
    }
    let resources = anything ? [] : permission.resources
    let text = resources.isEmpty ? summary : "\(summary): \(resources[0])"
    let body = permission.isBigThing ? permission.message.flatMap(\.nonBlank) ?? text : text
    return PushShown(kind: .permission, title: title, body: body)
  }

  private static func questionShown(_ title: String, _ form: PushMessage.Form, _ body: String?) -> PushShown {
    let field = form.fields.first
    let question = field?.description.flatMap(\.nonBlank)
      ?? field?.title.flatMap(\.nonBlank)
      ?? body.flatMap(\.nonBlank)
      ?? "Has a question"
    let text = question.components(separatedBy: .newlines)
      .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
      .trimmingCharacters(in: .whitespaces) ?? question
    return PushShown(kind: .question, title: title, body: text)
  }

  private static func turnShown(_ title: String, _ turn: PushMessage.Turn) -> PushShown? {
    if turn.outcome == "succeeded" {
      let lines = plainLines(turn.text ?? "")
      return PushShown(kind: .finished, title: title, body: lines.last ?? "Finished")
    }
    guard turn.outcome == "failed" else { return nil }
    return PushShown(kind: .failed, title: title, body: failure(turn))
  }

  /// Markdown as the plain lines a notification can show.
  private static func plainLines(_ markdown: String) -> [String] {
    var lines: [String] = []
    for raw in markdown.components(separatedBy: .newlines) {
      var line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("```") { continue }
      line = line.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
      line = line.replacingOccurrences(of: "^[-*+]\\s+", with: "• ", options: .regularExpression)
      line = line.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
      line = line.replacingOccurrences(of: "**", with: "")
        .replacingOccurrences(of: "__", with: "")
        .replacingOccurrences(of: "`", with: "")
      if !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines.append(line) }
    }
    return lines
  }

  private static func failure(_ turn: PushMessage.Turn) -> String {
    if turn.errorType == "provider.rate-limit" {
      let seconds = Int((turn.retryAfterMs ?? 0) / 1000)
      if seconds <= 0 { return "Rate limited" }
      if seconds < 90 {
        return seconds == 1
          ? "Rate limited. Try again in 1 second."
          : "Rate limited. Try again in \(seconds) seconds."
      }
      let minutes = seconds / 60
      return minutes == 1
        ? "Rate limited. Try again in 1 minute."
        : "Rate limited. Try again in \(minutes) minutes."
    }
    if turn.errorType == "provider.auth" { return "The provider didn’t accept the sign-in" }
    return turn.errorMessage.flatMap(\.nonBlank) ?? "Failed"
  }
}

nonisolated private extension String {
  /// The string itself when it has a non-space character, as Android's `isNotBlank`.
  var nonBlank: String? {
    trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
  }
}
