import Foundation

/// The calm stream: one line for each step (a sign, a plain verb, the file or
/// thing), and the same kind in a row folds into one. Pure, so the folding and
/// the words are unit-tested apart from the views (`StepRows.swift`).
nonisolated struct StepLine: Equatable, Identifiable, Sendable {
  enum Step: String, Sendable {
    case read, edit, write, search, find, web, run, plan, use

    /// The name in `shared/step-signs`.
    var sign: String {
      switch self {
      case .search: "grep"
      case .plan: "todo"
      case .use: "plug"
      default: rawValue
      }
    }

    var done: String {
      switch self {
      case .read: "Read"
      case .edit: "Edit"
      case .write: "Write"
      case .search: "Search"
      case .find: "Find"
      case .web: "Look up"
      case .run: "Run"
      case .plan: "Plan"
      case .use: "Use"
      }
    }

    var doing: String {
      switch self {
      case .read: "Reading"
      case .edit: "Editing"
      case .write: "Writing"
      case .search: "Searching"
      case .find: "Finding"
      case .web: "Looking up"
      case .run: "Running"
      case .plan: "Planning"
      case .use: "Using"
      }
    }

    func counted(_ count: Int) -> String {
      switch self {
      case .read, .edit, .write: "\(count) files"
      case .search, .find: "\(count) searches"
      case .web: "\(count) pages"
      case .run: "\(count) commands"
      case .plan, .use: "\(count) times"
      }
    }

    init(tool name: String) {
      let plain = name.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
      if ["websearch", "imagesearch", "webfetch", "webscrape"].contains(where: plain.hasSuffix) {
        self = .web
        return
      }
      self = switch plain {
      case "read", "list": .read
      case "grep", "codesearch": .search
      case "glob": .find
      case "write": .write
      case "edit", "patch", "applypatch", "multiedit": .edit
      case "shell", "bash", "execute": .run
      case "todowrite", "todoread": .plan
      default: .use
      }
    }
  }

  /// A run of tool work, in order: steps, and the rows that keep their own look.
  enum Item: Equatable, Identifiable, Sendable {
    case step(StepLine)
    case row(InlineToolRow)

    var id: String {
      switch self {
      case let .step(line): line.id
      case let .row(row): row.id
      }
    }
  }

  /// The first member's ID, so the line keeps its place as others fold into it.
  var id: String
  var memberIDs: [String]
  var step: Step
  var calls: [OpenCodeToolCall]

  var isRunning: Bool { calls.contains { $0.status == .running || $0.status == .streaming } }
  var isFailed: Bool { calls.contains { $0.status == .error && $0.decline == nil } }
  var isDenied: Bool { calls.contains { $0.decline != nil } }
  var verb: String { isRunning ? step.doing : step.done }

  /// The file or thing; several different ones are counted.
  var thing: String {
    if step == .use, let first = calls.first {
      return calls.count == 1 ? first.displayName : "\(first.displayName) ×\(calls.count)"
    }
    var names: [String] = []
    for name in calls.compactMap(\.subtitle) where !names.contains(name) { names.append(name) }
    if calls.count == 1 { return names.first ?? "" }
    if names.count == 1 { return "\(names[0]) ×\(calls.count)" }
    return step.counted(names.isEmpty ? calls.count : names.count)
  }

  /// What VoiceOver says: “Edit index.html, done”.
  var spoken: String {
    let state = isRunning ? "in progress" : isFailed ? "failed" : isDenied ? "denied" : "done"
    return "\([verb, thing].filter { !$0.isEmpty }.joined(separator: " ")), \(state)"
  }

  /// Lines added and removed, for the quiet numbers.
  var changed: (added: Int, removed: Int) {
    calls.reduce((0, 0)) { total, call in
      let lines = Self.changes(call)
      return (total.0 + lines.count { $0.added }, total.1 + lines.count { !$0.added })
    }
  }

  struct Change: Equatable, Sendable {
    var added: Bool
    var text: String
  }

  /// The added and removed lines of an edit: from the patch the server sent,
  /// else from the call's own old and new text, else the file it wrote.
  static func changes(_ call: OpenCodeToolCall) -> [Change] {
    guard ["edit", "write", "patch", "apply_patch", "multiedit"].contains(call.name) else { return [] }
    var lines: [Change] = []
    if case let .array(files)? = call.metadata["files"] {
      lines = files.compactMap { $0.object?["patch"]?.string }.flatMap(patchLines)
    }
    if !lines.isEmpty { return lines }
    let input = call.input.object
    func split(_ text: String?) -> [String] {
      guard var text, !text.isEmpty else { return [] }
      if text.hasSuffix("\n") { text.removeLast() }
      return text.components(separatedBy: "\n")
    }
    if let old = input?["oldString"]?.string, let new = input?["newString"]?.string {
      return split(old).map { .init(added: false, text: $0) } + split(new).map { .init(added: true, text: $0) }
    }
    return call.name == "write" ? split(input?["content"]?.string).map { .init(added: true, text: $0) } : []
  }

  /// The added and removed lines of one unified patch.
  static func patchLines(_ patch: String) -> [Change] {
    var lines: [Change] = []
    var inHunk = false
    for line in patch.split(separator: "\n", omittingEmptySubsequences: false) {
      if line.hasPrefix("@@") { inHunk = true; continue }
      guard inHunk, let mark = line.first, mark == "+" || mark == "-" else { continue }
      lines.append(.init(added: mark == "+", text: String(line.dropFirst())))
    }
    return lines
  }

  private var settledWell: Bool { !isRunning && !isFailed && !isDenied }

  private func folds(with next: StepLine) -> Bool {
    step == next.step && settledWell && next.settledWell && (step != .use || calls.first?.name == next.calls.first?.name)
  }

  /// The tool still running nearest the end, for the line that stays on screen
  /// while the reader is scrolled away.
  static func inWork(_ items: [OpenCodeTranscriptItem]) -> StepLine? {
    let running = items.suffix(24).last {
      if case let .tool(_, call) = $0 { call.status == .running || call.status == .streaming } else { false }
    }
    guard let running, case let .step(line)? = self.items(InlineToolRow.rows([running])).last else { return nil }
    return line
  }

  static func items(_ rows: [InlineToolRow]) -> [Item] {
    var items: [Item] = []
    for row in rows {
      let calls: [OpenCodeToolCall]
      switch row.kind {
      case let .reads(reads): calls = reads
      case let .tool(call) where call.name != "subagent" && call.name != "task" && call.questions == nil: calls = [call]
      default:
        items.append(.row(row))
        continue
      }
      let line = StepLine(id: row.id, memberIDs: row.memberIDs, step: Step(tool: calls[0].name), calls: calls)
      if case var .step(last)? = items.last, last.folds(with: line) {
        last.memberIDs += line.memberIDs
        last.calls += line.calls
        items[items.count - 1] = .step(last)
      } else {
        items.append(.step(line))
      }
    }
    return items
  }
}
