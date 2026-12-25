import Foundation

/// The two sides of the app: Chat, the plain chat side, and Code, the side that builds
/// things. Ported from the desktop's chat-side-model.ts, with its folder rule.
nonisolated enum ChatSide: String, CaseIterable, Sendable, Identifiable {
  case chat, code

  var id: Self { self }

  var title: String {
    switch self {
    case .chat: "Chat"
    case .code: "Code"
    }
  }
}

/// Which side a chat is on, which sides a computer has, and where a Chat chat keeps its
/// folder. The same rules as the desktop's `chat-side-model.ts`.
nonisolated enum ChatSideModel {
  /// The agent every chat of the Chat side runs with. No other side uses it.
  static let chatAgent = "chat"

  /// The side a chat belongs to, from the agent that runs it. A chat with no agent is Code.
  static func side(of agent: String?) -> ChatSide {
    agent == chatAgent ? .chat : .code
  }

  /// The side the first look lands on: Code when there is a chat that is not a Chat chat.
  static func firstSide(hasCodeChat: Bool) -> ChatSide {
    hasCodeChat ? .code : .chat
  }

  /// The sides a computer has: Chat and Code when it lists the chat agent, Code alone otherwise.
  static func sides(knowsChat: Bool) -> [ChatSide] {
    knowsChat ? [.chat, .code] : [.code]
  }

  /// `<home>/OpenRho/Chats/<YYYY-MM-DD>-<8 letters or digits>`, joined the way the home path
  /// is written, so a Windows path keeps its backslashes.
  static func chatFolder(home: String, day: Date, id: String, calendar: Calendar = .autoupdatingCurrent) -> String {
    let separator = home.contains("\\") ? "\\" : "/"
    var trimmed = home
    while trimmed.hasSuffix("/") || trimmed.hasSuffix("\\") {
      trimmed.removeLast()
    }
    return [trimmed, "OpenRho", "Chats", chatName(day: day, id: id, calendar: calendar)]
      .joined(separator: separator)
  }

  /// The folder's own name: the day it started and eight letters or digits, so it sorts by
  /// day and never repeats.
  static func chatName(day: Date, id: String, calendar: Calendar = .autoupdatingCurrent) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: day)
    let year = parts.year ?? 0
    let month = parts.month ?? 1
    let dayOfMonth = parts.day ?? 1
    return String(format: "%04d-%02d-%02d-%@", year, month, dayOfMonth, eight(id))
  }

  /// Eight letters or digits from whatever the id holds.
  static func eight(_ id: String) -> String {
    var kept = id.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    while kept.count < 8 {
      kept.append("0")
    }
    return String(kept.prefix(8))
  }

  /// Whether a folder is a person's home folder or the computer's root.
  static func isHomeFolder(_ directory: String) -> Bool {
    OpenCodeProject.isHomeFolder(directory)
  }

  /// The folder a Chat chat can start under; nil when the computer's default folder is a project.
  static func chatHome(_ directory: String?) -> String? {
    guard let directory, isHomeFolder(directory) else { return nil }
    return directory
  }
}
