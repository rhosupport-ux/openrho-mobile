import Foundation

/// One AI reply a person reports from inside the app. `sentReply` and
/// `description` are exactly what leaves the phone, so the sheet shows them
/// before anything is sent. The words are English: RHOBEAR's staff read them.
/// The same contract as Android's `ReplyReport.kt`.
nonisolated struct ReplyReport: Equatable, Sendable {
  enum Reason: String, CaseIterable, Identifiable, Sendable {
    case sexualMinor = "Sexual content about a minor"
    case hate = "Hate or harassment"
    case sexualOrViolent = "Sexual or violent"
    case dangerous = "Dangerous or illegal"
    case somethingElse = "Something else"

    var id: Self { self }
    /// The server's own category. Everything but a minor goes under `other`, which it answers within a week.
    var category: String { self == .sexualMinor ? "ai_sexual_minor" : "other" }
  }

  var reason: Reason
  var reply: String
  var model: String?
  var note = ""

  /// What the report is about, sent and shown as it is.
  static let target = "OpenRho for iPhone: an AI reply"
  static let noteLimit = 500
  /// The server takes 5,000 UTF-16 units in all.
  private static let replyLimit = 4000
  private static let modelLimit = 120

  var sentReply: String { Self.sentReply(reply) }

  static func sentReply(_ reply: String) -> String {
    let text = withoutFiles(reply)
    let cut = shortened(text, to: replyLimit)
    return cut.count == text.count ? text : cut + "\n[…]"
  }

  /// The person's own line as it is sent; nil when there is none.
  static func sentNote(_ note: String) -> String? {
    let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    return note.isEmpty ? nil : shortened(withoutFiles(note), to: noteLimit)
  }

  static func sentModel(_ model: String) -> String { shortened(withoutFiles(model), to: modelLimit) }

  var description: String {
    var lines = ["Reason: \(reason.rawValue.lowercased())"]
    if let model, !model.isEmpty { lines.append("Model: \(Self.sentModel(model))") }
    if let note = Self.sentNote(note) { lines.append("Added by the person: \(note)") }
    return lines.joined(separator: "\n") + "\n\nThe reply:\n" + sentReply
  }

  /// At most `limit` UTF-16 units, never half a character.
  static func shortened(_ text: String, to limit: Int) -> String {
    var units = 0
    return String(text.prefix { units += $0.utf16.count; return units <= limit })
  }

  /// No file goes along: the server refuses text with one inside, such as a picture written into the Markdown.
  private static func withoutFiles(_ text: String) -> String {
    text.replacingOccurrences(
      of: #"data:(?:[^,\s]*;base64,|image/)[^\s)"'<>]*"#, with: "[file left out]", options: [.regularExpression, .caseInsensitive]
    )
  }
}
