import Foundation

/// Something a session's agent chose to show its person (`metadata.forYou`,
/// written by the server's `for_you` tool). It is text to read, never an
/// action to run: an answer is an ordinary message to the session, which
/// takes the card down on the server.
nonisolated struct ForYouCard: Equatable, Codable, Identifiable, Sendable {
  struct Choice: Equatable, Hashable, Codable, Sendable {
    var label: String
    var detail: String? = nil
  }

  struct File: Equatable, Codable, Sendable {
    var path: String
    var mime: String
  }

  var id: String
  var sessionID: String
  /// When the agent put it up, in epoch milliseconds.
  var time: Double = 0
  var title: String
  var text: String? = nil
  /// Whether the agent waits for an answer. Such a card has no Done.
  var asks = false
  /// The first is the agent's own pick.
  var choices: [Choice] = []
  var files: [File] = []
  var page: String? = nil

  /// The key in a session's metadata.
  static let metadataKey = "forYou"

  /// What stands under the title, as the transcript draws a reply: its
  /// words, then what there is to see.
  var markdown: String {
    var parts: [String] = []
    if let words = text?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty { parts.append(words) }
    for file in files {
      let name = file.path.split(separator: "/").last.map(String.init) ?? file.path
      parts.append("![\(name.replacingOccurrences(of: "]", with: ""))](<\(file.path)>)")
    }
    if let page { parts.append("<\(page)>") }
    return parts.joined(separator: "\n\n")
  }
}

// In an extension, so the memberwise initializer stays synthesized.
nonisolated extension ForYouCard {
  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    sessionID = try container.decode(String.self, forKey: .sessionID)
    time = try container.decodeIfPresent(Double.self, forKey: .time) ?? 0
    title = try container.decode(String.self, forKey: .title)
    text = try container.decodeIfPresent(String.self, forKey: .text)
    asks = try container.decodeIfPresent(Bool.self, forKey: .asks) ?? false
    choices = try container.decodeIfPresent([Choice].self, forKey: .choices) ?? []
    files = try container.decodeIfPresent([File].self, forKey: .files) ?? []
    page = try container.decodeIfPresent(String.self, forKey: .page)
  }

  /// Nil for a card this app can't read, or one a fork or subagent only
  /// inherited with its parent's metadata.
  static func read(_ metadata: [String: OpenCodeJSONValue]?, sessionID: String) -> ForYouCard? {
    guard let value = metadata?[metadataKey], let data = try? JSONEncoder().encode(value),
          let card = try? JSONDecoder().decode(ForYouCard.self, from: data), card.sessionID == sessionID else { return nil }
    return card
  }
}
