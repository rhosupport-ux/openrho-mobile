import Foundation

/// What a group of tool calls did, in a person's words: “Searched the web,
/// read 6 pages”. In the order it happened; past two kinds, “and more”.
nonisolated enum ToolSummary {
  private enum Deed: Hashable {
    case searchedWeb, searchedFiles, readPages, readFiles, changedFiles, ranCommands, ranScripts, askedAgents
    case used(String)

    var namesThings: Bool { self == .readFiles || self == .changedFiles || self == .readPages }
  }

  static func of(_ calls: [OpenCodeToolCall]) -> String {
    var order: [Deed] = [], count: [Deed: Int] = [:], names: [Deed: [String]] = [:]
    // A script is told by the calls it made.
    for call in calls.flatMap(told) {
      let deed = deed(call.name)
      if count[deed] == nil { order.append(deed) }
      count[deed, default: 0] += call.count
      if let name = call.about, names[deed]?.contains(name) != true { names[deed, default: []].append(name) }
    }
    let parts = order.map { words($0, count[$0] ?? 1, names[$0] ?? []) }
    guard let first = parts.first else { return "" }
    let shown = [first] + parts.dropFirst().prefix(1).map { $0.prefix(1).lowercased() + $0.dropFirst() }
    return shown.joined(separator: ", ") + (parts.count > 2 ? ", and more" : "")
  }

  private static func deed(_ name: String) -> Deed {
    let plain = name.lowercased().replacing("_", with: "").replacing("-", with: "")
    if plain.hasSuffix("websearch") || plain.hasSuffix("imagesearch") { return .searchedWeb }
    if plain.hasSuffix("webfetch") || plain.hasSuffix("webscrape") { return .readPages }
    return switch plain {
    case "read", "list": .readFiles
    case "grep", "glob", "codesearch": .searchedFiles
    case "write", "edit", "patch", "applypatch", "multiedit": .changedFiles
    case "shell", "bash": .ranCommands
    case "execute": .ranScripts
    case "subagent", "task": .askedAgents
    default: .used(OpenCodeToolCall.displayName(for: name))
    }
  }

  /// One call to tell: its tool, and the file or the site it was about, so the same one counts once.
  private struct Told {
    var name: String
    var about: String?
    var count = 1
  }

  /// A script's own look through the tool catalog is nobody's news.
  private static func told(_ call: OpenCodeToolCall) -> [Told] {
    let made = call.scriptCalls?.calls.filter { $0.tool != "search" } ?? []
    guard made.isEmpty else {
      return made.map { Told(name: $0.tool, about: deed($0.tool).namesThings ? $0.detail : nil, count: $0.count) }
    }
    func string(_ keys: String...) -> String? { keys.lazy.compactMap { call.input.object?[$0]?.string?.nonEmpty }.first }
    return [Told(name: call.name, about: deed(call.name).namesThings ? string("path", "filePath", "file_path", "url") : nil)]
  }

  private static func words(_ deed: Deed, _ calls: Int, _ names: [String]) -> String {
    // Calls that name nothing still count.
    let count = names.isEmpty ? calls : names.count
    let file = count == 1 ? names.first.map { ($0.replacing("\\", with: "/") as NSString).lastPathComponent } : nil
    switch deed {
    case .searchedWeb: return "Searched the web"
    case .searchedFiles: return "Searched the files"
    case .readPages: return count == 1 ? "Read \(names.first.flatMap(site) ?? "a page")" : "Read \(count) pages"
    case .readFiles: return count == 1 ? "Read \(file ?? "a file")" : "Read \(count) files"
    case .changedFiles: return count == 1 ? "Changed \(file ?? "a file")" : "Changed \(count) files"
    case .ranCommands: return calls == 1 ? "Ran a command" : "Ran \(calls) commands"
    case .ranScripts: return calls == 1 ? "Ran a script" : "Ran \(calls) scripts"
    case .askedAgents: return calls == 1 ? "Asked an agent" : "Asked \(calls) agents"
    case let .used(name): return calls == 1 ? "Used \(name)" : "Used \(name) \(calls) times"
    }
  }

  private static func site(_ url: String) -> String? {
    guard let host = URL(string: url)?.host() else { return nil }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }
}
