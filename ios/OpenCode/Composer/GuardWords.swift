import Foundation

/// What the question card says about a big thing, in the computer's own words
/// (rho `packages/app/src/openrho/guard/words.ts`).
nonisolated enum GuardWords {
  struct Row: Equatable, Identifiable {
    var name: String
    var text: String
    /// It cannot be taken back.
    var warns = false
    var id: String { name + text }
  }

  static func symbol(_ kind: String) -> String {
    switch kind {
    case "delete", "wipe": "trash"
    case "overwrite", "change": "pencil"
    case "send", "publish", "connector": "arrow.up.right"
    case "money", "rules": "lock"
    case "secret": "key"
    case "install": "plus"
    case "system": "gearshape"
    case "server": "desktopcomputer"
    default: "eye"
    }
  }

  static func title(agent: String, _ question: GuardQuestion) -> String {
    "\(agent) wants to \(wants(question.first))"
  }

  /// The end of "Rho wants to …".
  static func wants(_ finding: GuardQuestion.Finding) -> String {
    let isPath = ["delete", "wipe", "overwrite", "change"].contains(finding.kind)
    let what = finding.target.map { isPath ? lastName($0) : $0 } ?? ""
    let isAdmin = ["root", "administrator"].contains(finding.user?.lowercased())
    return switch finding.say {
    case "wipe": "wipe \(what)"
    case "delete.folder": "delete the whole folder \(what)"
    case "delete.many": "delete many files in \(what)"
    case "delete.outside": "delete \(what), outside this chat’s folder"
    case "delete.work": "throw away work that is not saved in git"
    case "overwrite": "change \(what), outside this chat’s folder"
    case "send.mail": "send a mail in your name"
    case "send.web": "send something to \(what)"
    case "send.github": "post on GitHub in your name"
    case "send.connector": "send something in your name"
    case "publish.main": "put your work on \(what)"
    case "publish.force": "overwrite \(what) for everybody"
    case "publish.branch": "delete \(what) for everybody"
    case "publish.package": "publish a package for everybody"
    case "publish.site": "put a new version online"
    case "money": "spend money: \(what)"
    case "secret.read": "read \(what), where keys or passwords are"
    case "secret.write": "change \(what), where keys or passwords are"
    case "install.add": "install \(what) on this computer"
    case "install.remove": "remove \(what) from this computer"
    case "install.connector": "add the connector \(what)"
    case "system.admin": "work as an administrator"
    case "system.startup": "start something by itself on this computer"
    case "system.firewall": "change the firewall or the virus protection"
    case "system.settings": "change a setting of this computer"
    case "rules": "change what it may do itself"
    case "server" where isAdmin: "go into \(what), another computer, as an administrator"
    case "server": "go into \(what), another computer"
    case "hidden": "run something nobody can read beforehand"
    case "change.file": "change \(what)"
    case "change.command": "run a command that changes something"
    case "change.tool": "use \(what)"
    case "connector.write": "change something in \(what)"
    case "connector.send": "send something with \(what)"
    case "connector.delete": "delete something in \(what)"
    case "connector.unmarked": "use \(what), which does not say whether it changes something"
    default: finding.title
    }
  }

  static func rows(_ question: GuardQuestion, input: OpenCodeJSONValue?) -> [Row] {
    let first = question.first
    var rows: [Row] = []
    if let place = whereItIs(question) { rows.append(Row(name: "Where", text: place)) }
    if first.kind == "connector" || first.kind == "money" {
      rows += letter(input)
      if first.kind == "connector", let target = first.target { rows.append(Row(name: "With", text: target)) }
    }
    if first.kind == "server", let user = first.user { rows.append(Row(name: "As", text: user)) }
    rows += question.findings.dropFirst().map { Row(name: "Also", text: wants($0)) }
    if let why = question.why { rows.append(Row(name: "Why", text: why)) }
    if let undo = undo(first) { rows.append(undo) }
    return rows
  }

  /// Exactly what a lasting yes allows.
  static func allows(_ question: GuardQuestion, level: GuardLevel) -> String {
    question.findings.map { finding in
      finding.kind == "server" ? "\(finding.allows) (\(level == .look ? "Look Only" : "May Change Things"))" : finding.allows
    }.joined(separator: ", ")
  }

  static func scope(_ scope: GuardScope, _ question: GuardQuestion) -> (title: String, detail: String?) {
    switch scope {
    case .chat: ("In This Chat", nil)
    case .folder: ("In This Folder", lastName(question.folder))
    case .server: ("On This Server", question.server?.target)
    case .connector: ("With This Connector", question.first.target)
    case .everywhere: ("Everywhere on This Computer", nil)
    }
  }

  static func levelText(_ level: GuardLevel, agent: String, _ question: GuardQuestion) -> String {
    switch level {
    case .look where question.askedLevel == .change:
      "This one is more than a look: it is stopped, and \(agent) hears that it may only look."
    case .look: "It reads and lists. OpenRho stops every command it doesn’t know as reading."
    case .change where question.server?.live == true:
      "This server is marked Live: people use it now. So each time is asked, never Always."
    case .change: "It can change, restart and delete there."
    }
  }

  /// The last part of a path; anything else as it is.
  static func lastName(_ target: String) -> String {
    target.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? target
  }

  private static func whereItIs(_ question: GuardQuestion) -> String? {
    let first = question.first
    if first.kind == "publish", first.say != "publish.package" {
      return "\(lastName(question.folder)), for everybody who uses it"
    }
    guard let target = first.target, ["delete", "wipe", "overwrite"].contains(first.kind) else { return nil }
    let place = "\(place(target, in: question.folder)), on the computer"
    guard let count = first.count.map({ Int($0) }) else { return place }
    return "\(place). \(count) \(count == 1 ? "file" : "files")"
  }

  /// A path as a person says it: under the chat's folder by the folder's own name.
  private static func place(_ target: String, in folder: String) -> String {
    let root = String(folder.reversed().drop { $0 == "/" || $0 == "\\" }.reversed())
    if target == root { return lastName(root) }
    guard target.hasPrefix(root) else { return target }
    let rest = target.dropFirst(root.count)
    return rest.first == "/" || rest.first == "\\" ? lastName(root) + rest : target
  }

  private static func undo(_ finding: GuardQuestion.Finding) -> Row? {
    guard finding.undo == "yes" || finding.undo == "no" else { return nil }
    if finding.say == "publish.main" { return Row(name: "Undo", text: "Yes, with another change on top") }
    if finding.kind == "server" { return nil }
    if finding.undo == "yes" { return Row(name: "Undo", text: "Yes") }
    if finding.kind == "delete" || finding.kind == "wipe" {
      return Row(name: "Undo", text: "No. It does not go to the Recycle Bin", warns: true)
    }
    if finding.kind == "send" || finding.say == "connector.send" { return Row(name: "Undo", text: "No. Sent is sent", warns: true) }
    return Row(name: "Undo", text: "No", warns: true)
  }

  /// What a connector would send: to whom, about what, and the words.
  private static func letter(_ input: OpenCodeJSONValue?) -> [Row] {
    guard let object = input?.object else { return [] }
    let fields = Dictionary(object.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
    let names: [(String, [String])] = [
      ("To", ["to", "recipient", "recipients", "email", "channel"]),
      ("About", ["subject", "title"]),
      ("Says", ["body", "message", "text", "content"]),
    ]
    return names.compactMap { row, keys in
      keys.lazy.compactMap { fields[$0].flatMap(words) }.first.map { Row(name: row, text: $0) }
    }
  }

  private static func words(_ value: OpenCodeJSONValue) -> String? {
    if case let .array(items) = value { return items.compactMap(\.string).joined(separator: ", ").nonEmpty }
    return value.string?.nonEmpty
  }
}
