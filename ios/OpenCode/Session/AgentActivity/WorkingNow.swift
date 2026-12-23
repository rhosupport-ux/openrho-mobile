import Foundation

/// What a running turn is doing right now, for the Working line.
nonisolated enum WorkingNow: Equatable, Sendable {
  /// The latest tool still running. Its `id` starts a new clock for the same command run twice;
  /// `looks` when it only reads or searches.
  case using(String, id: String = "", looks: Bool = false)
  case thinking(LiveThought)
  case answering
  /// A step is under way and nothing of it has come.
  case waiting

  /// The session reads itself again after 20 quiet seconds
  /// (`State.watchdogSeconds`), so by now it has checked the connection.
  static let silence = 30

  private static let looking: Set<String> = ["read", "list", "glob", "grep", "webfetch", "websearch"]

  /// Without the time: the line's identity, and what VoiceOver reads.
  var title: String {
    switch self {
    case let .using(title, _, _): title
    case .thinking: "Thinking"
    case .answering: "Writing the answer"
    case .waiting: "Waiting for the model"
    }
  }

  func line(at now: Date, arrival: WorkingArrival, isChecking: Bool = false) -> String {
    // Only words that were flowing can stop: a long command is no silence.
    let quiet: Int? = switch self {
    case let .thinking(thought): thought.heard.map { Self.seconds($0, now) }
    case .answering: Self.seconds(arrival.at, now)
    case .using, .waiting: nil
    }
    if let quiet, quiet >= Self.silence {
      return "No word for \(Self.time(quiet))" + (isChecking ? ". Checking the connection" : "")
    }
    switch self {
    case let .thinking(thought):
      return thought.since.map { "\(title), \(Self.time(Self.seconds($0, now)))" } ?? title
    case .answering: return title
    case .using, .waiting:
      let seconds = Self.seconds(arrival.at, now)
      return seconds < 1 || !arrival.sawStart ? title : "\(title), \(Self.time(seconds))"
    }
  }

  static func time(_ seconds: Int) -> String {
    seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min \(seconds % 60) s"
  }

  private static func seconds(_ since: Date, _ now: Date) -> Int { max(0, Int(now.timeIntervalSince(since))) }

  static func of(_ items: [OpenCodeTranscriptItem], thought: LiveThought?) -> Self {
    var last: Self?
    search: for item in items.reversed() {
      switch item {
      case .userText, .userImages, .userFiles: break search
      case let .tool(id, call) where call.status == .running || call.status == .streaming:
        return .using(title(of: call), id: id, looks: looking.contains(call.name))
      case let .assistantMarkdown(_, _, inProgress) where inProgress == true && last == nil:
        last = .answering
      default: continue
      }
    }
    // The stream's own word on a thought beats a reply it came after.
    if let thought { return .thinking(thought) }
    return last ?? .waiting
  }

  static func title(of call: OpenCodeToolCall) -> String {
    /// Short enough that the seconds after it stay on the line; a command shares it with Move to Background.
    func cut(_ text: String, _ most: Int = 28) -> String { text.count > most ? text.prefix(most - 1).trimmingCharacters(in: .whitespaces) + "…" : text }
    func string(_ key: String) -> String? {
      call.input.object?[key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        .split(whereSeparator: \.isNewline).first.map(String.init)
    }
    let path = ["path", "filePath", "file_path"].lazy.compactMap(string).first ?? writtenPath(call.input.string)
    let file = path.map { ($0.replacing("\\\\", with: "/") as NSString).lastPathComponent }
    let said: String? = switch call.name {
    case "read", "list": file.map { "Reading \(cut($0))" }
    case "webfetch": string("url").map { "Reading \(cut(site($0)))" }
    case "write": file.map { "Writing \(cut($0))" }
    case "edit", "patch", "apply_patch": file.map { "Editing \(cut($0))" }
    case "grep", "glob": string("pattern").map { "Searching for “\(cut($0))”" }
    case "websearch": string("query").map { "Searching for “\(cut($0))”" }
    case "shell", "bash": string("command").map { "Running \(cut($0, 20))" }
    case "subagent", "task": (string("agent") ?? string("subagent_type")).map { "Asking \(cut($0))" }
    default: nil
    }
    return said ?? [call.displayName, call.subtitle.map { cut($0) }].compactMap(\.self).joined(separator: " ")
  }

  /// The file a call still being written names: its input is a piece of JSON until it ends.
  private static func writtenPath(_ json: String?) -> String? {
    guard let json, let match = json.prefix(2_000).firstMatch(of: /"(?:path|filePath|file_path)"\s*:\s*"([^"]+)"/) else { return nil }
    return String(match.1)
  }

  private static func site(_ url: String) -> String {
    guard let host = URL(string: url)?.host() else { return url }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
}

/// When a `WorkingNow` came, or its latest words did. `sawStart` is false for what was already going on
/// when the screen opened: its seconds would be too few.
nonisolated struct WorkingArrival: Equatable, Sendable {
  var what: WorkingNow
  var at: Date
  var sawStart: Bool
}

/// A thought on the stream. Its words aren't kept here (`ThoughtWords`), only that they come.
nonisolated struct LiveThought: Equatable, Sendable {
  /// Its row's, once it is over.
  var id: String?
  /// Nil when it was under way before this screen listened.
  var since: Date?
  /// When its latest words came: nil when its maker sends none.
  var heard: Date?

  /// As fine as the line's seconds, without a new state for every word.
  static let step: TimeInterval = 1

  static func after(_ events: [OpenCodeLiveContentEvent], _ thought: LiveThought?, now: @autoclosure () -> Date) -> LiveThought? {
    var thought = thought
    for event in events {
      switch event {
      case let .reasoningStarted(messageID, ordinal, _):
        thought = LiveThought(id: OpenCodeThought.id(messageID, ordinal), since: now())
      case let .reasoningDelta(messageID, ordinal, _, _):
        var next = thought ?? LiveThought(id: OpenCodeThought.id(messageID, ordinal))
        let now = now()
        if next.heard.map({ now.timeIntervalSince($0) >= step }) ?? true { next.heard = now }
        thought = next
      default:
        thought = nil
      }
    }
    return thought
  }
}

/// The running thought's words. Kept apart from `LiveThought`, so a screen that
/// doesn't show them isn't drawn again for every one.
nonisolated struct ThoughtWords: Equatable, Sendable {
  var id: String
  /// By the server's clock, as its end will be.
  var startedAt: Date?
  var text = ""
  /// False when it was under way before this phone listened: its first words are missing.
  var isWhole = false

  static func after(_ event: OpenCodeLiveContentEvent, _ words: ThoughtWords?) -> ThoughtWords? {
    switch event {
    case let .reasoningStarted(messageID, ordinal, at):
      return ThoughtWords(id: OpenCodeThought.id(messageID, ordinal), startedAt: at, isWhole: true)
    case let .reasoningDelta(messageID, ordinal, delta, accumulatedText):
      let id = OpenCodeThought.id(messageID, ordinal)
      var next = words.flatMap { $0.id == id ? $0 : nil } ?? ThoughtWords(id: id)
      if let accumulatedText {
        next.text = accumulatedText
        next.isWhole = true
      } else {
        next.text += delta
      }
      return next
    case .stepStarted, .stepStreamed:
      return words
    default:
      return nil
    }
  }

  /// What there is to show. `read` is what the session's last read had of it,
  /// from OpenRho 2.6 on: it may end where the heard words begin, or inside them.
  func shown(read: String?) -> String {
    if isWhole { return text }
    guard let read = read?.nonEmpty else { return text.isEmpty ? "" : "… " + text }
    // A few letters match by chance: only a longer stretch counts as the same words.
    let least = 8
    if text.isEmpty || read.hasSuffix(text) || (text.utf8.count >= least && read.contains(text)) { return read }
    let end = Array(read.utf8.suffix(4_000)), start = Array(text.utf8.prefix(4_000))
    let most = min(end.count, start.count)
    guard most >= least,
          let twice = (least...most).reversed().first(where: { end.suffix($0).elementsEqual(start.prefix($0)) })
    else { return read + text }
    return read + String(decoding: text.utf8.dropFirst(twice), as: UTF8.self)
  }
}

/// What the person chose for the running turn's thoughts; the next turn follows Settings again.
nonisolated struct ThoughtChoice: Equatable, Sendable {
  var run: Int?
  var isOpen: Bool
}
