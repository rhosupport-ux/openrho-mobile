import Foundation

/// What a mail server said no to, so the page can say it in the person's words.
public enum MailError: Error, Equatable {
  /// The server didn't take the address or its password. Its own words are left out: some repeat the address.
  case refused
  /// Only a sign-in page of the company gets in.
  case noPasswords
  /// What answers there isn't a mail server, or it broke the rules.
  case notMail
  /// It couldn't prove that it is the server it says.
  case notSafe
  /// Nobody knows a server of that name.
  case noServer
  case silent
  case brokeOff
}

/// The open connection to a server. Tests give their own.
public protocol MailLine: Sendable {
  func send(_ data: Data) async throws
  /// The next bytes, or nil when the server hung up.
  func receive() async throws -> Data?
  func close()
}

/// One mail as the server sent it: the first `MailReader.part` bytes, which hold its head and its words.
public struct RawMail: Sendable, Equatable {
  public var uid: Int
  public var bytes: [UInt8]
}

/// The few words of IMAP that read (RFC 3501; Android `MailReader`). There is no command here that
/// changes a mailbox: EXAMINE opens it read-only, and BODY.PEEK leaves a mail unread.
public actor MailReader {
  public struct Inbox: Sendable {
    public var count: Int
    /// Changes when the server numbers its mails anew.
    public var validity: Int
  }

  public static let part = 65_536
  private static let most = 1_000_000
  private static let what = "(UID BODY.PEEK[]<0.\(part)>)"

  /// A piece of an answer: its text, with each byte block taken out and kept in `blocks`.
  private struct Answer {
    var text = ""
    var blocks: [[UInt8]] = []
  }

  private let line: any MailLine
  private var waiting: [UInt8] = []
  private var at = 0
  private var tags = 0

  public init(_ line: any MailLine) { self.line = line }

  public func greet() async throws {
    let hello = try await answer().text.uppercased()
    guard hello.hasPrefix("* OK") || hello.hasPrefix("* PREAUTH") else { throw MailError.notMail }
  }

  public func logIn(_ user: String, _ password: String) async throws {
    let can = try await ask("CAPABILITY").map { $0.text.uppercased() }.joined(separator: " ")
    guard !can.contains("LOGINDISABLED") else { throw MailError.noPasswords }
    _ = try await ask("LOGIN", words: [user, password], refused: .refused)
  }

  public func openInbox() async throws -> Inbox {
    let said = try await ask("EXAMINE INBOX")
    guard let count = said.lazy.compactMap({ $0.text.wholeNumber(between: "* ", and: " EXISTS") }).first else { throw MailError.notMail }
    return Inbox(count: count, validity: said.lazy.compactMap { $0.text.number(after: "[UIDVALIDITY ") }.first ?? 0)
  }

  /// The newest `count` mails, the oldest of them first.
  public func newest(_ count: Int, in inbox: Inbox) async throws -> [RawMail] {
    guard inbox.count > 0 else { return [] }
    return mails(try await ask("FETCH \(max(1, inbox.count - count + 1)):\(inbox.count) \(Self.what)"))
  }

  /// The numbers of the mails after `uid`, in order.
  public func after(_ uid: Int) async throws -> [Int] {
    let found = try await ask("UID SEARCH UID \(uid + 1):*")
      .filter { $0.text.uppercased().hasPrefix("* SEARCH") }
      .flatMap { $0.text.dropFirst(8).split(separator: " ").compactMap { Int($0) } }
    // "5:*" also means the last mail when that is number 3.
    return Set(found).filter { $0 > uid }.sorted()
  }

  public func mails(_ uids: [Int]) async throws -> [RawMail] {
    guard !uids.isEmpty else { return [] }
    return mails(try await ask("UID FETCH \(uids.map(String.init).joined(separator: ",")) \(Self.what)"))
  }

  public func bye() async {
    _ = try? await ask("LOGOUT")
    line.close()
  }

  private func mails(_ said: [Answer]) -> [RawMail] {
    said.compactMap { answer -> RawMail? in
      let words = answer.text.split(separator: " ", maxSplits: 3)
      guard words.count == 4, words[0] == "*", Int(words[1]) != nil, words[2].uppercased() == "FETCH",
            let uid = answer.text.number(after: "(UID ") ?? answer.text.number(after: " UID "), let bytes = answer.blocks.first ?? Self.quoted(answer.text)
      else { return nil }
      return RawMail(uid: uid, bytes: bytes)
    }.sorted { $0.uid < $1.uid }
  }

  /// A very short mail may come between quotes and not as a counted block.
  private static func quoted(_ text: String) -> [UInt8]? {
    guard let start = text.range(of: "BODY[]"), let open = text[start.upperBound...].firstIndex(of: "\"") else { return nil }
    var bytes: [UInt8] = [], escaped = false
    for sign in text[text.index(after: open)...].unicodeScalars {
      if escaped { bytes.append(UInt8(truncatingIfNeeded: sign.value)); escaped = false; continue }
      if sign == "\\" { escaped = true; continue }
      if sign == "\"" { return bytes }
      bytes.append(UInt8(truncatingIfNeeded: sign.value))
    }
    return nil
  }

  // MARK: A question and its answer

  private func ask(_ command: String, words: [String] = [], refused: MailError = .notMail) async throws -> [Answer] {
    tags += 1
    let tag = "a\(tags)"
    var out = Data("\(tag) \(command)".utf8)
    for word in words {
      // A name or password with a quote, a line break or an umlaut goes as a counted block, so it can't be read as a command.
      if word.unicodeScalars.allSatisfy({ (" "..."~").contains($0) && $0 != "\"" && $0 != "\\" }) {
        out += Data(" \"\(word)\"".utf8)
        continue
      }
      try await line.send(out + Data(" {\(word.utf8.count)}\r\n".utf8))
      while true {
        let go = try await answer().text
        if go.hasPrefix("+") { break }
        if go.hasPrefix("\(tag) ") { throw refused }
      }
      out = Data(word.utf8)
    }
    try await line.send(out + Data("\r\n".utf8))
    var said: [Answer] = []
    while true {
      let next = try await answer()
      guard next.text.hasPrefix("\(tag) ") else {
        said.append(next)
        continue
      }
      guard next.text.uppercased().hasPrefix("\(tag.uppercased()) OK") else { throw refused }
      return said
    }
  }

  /// One line, with the counted blocks inside it.
  private func answer() async throws -> Answer {
    var answer = Answer()
    while true {
      let text = try await textLine()
      answer.text += text
      guard text.hasSuffix("}"), let open = text.lastIndex(of: "{"), let size = Int(text[text.index(after: open)...].dropLast()) else { return answer }
      // We ask for 64 KB of a mail. A server that announces more is broken or means harm.
      guard size >= 0, size <= Self.most else { throw MailError.notMail }
      while waiting.count - at < size { try await more() }
      answer.blocks.append(Array(waiting[at..<at + size]))
      at += size
    }
  }

  private func textLine() async throws -> String {
    var from = at
    while true {
      if let end = waiting[from...].firstIndex(of: UInt8(ascii: "\n")) {
        var bytes = waiting[at..<end]
        at = end + 1
        if bytes.last == UInt8(ascii: "\r") { bytes.removeLast() }
        return String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
      }
      guard waiting.count - at <= Self.most else { throw MailError.notMail }
      let read = waiting.count - at
      try await more()
      from = at + read
    }
  }

  private func more() async throws {
    if at > 0 {
      waiting.removeFirst(at)
      at = 0
    }
    guard let next = try await line.receive() else { throw MailError.brokeOff }
    waiting += next
  }
}

private extension String {
  func number(after mark: String) -> Int? {
    guard let range = range(of: mark, options: .caseInsensitive) else { return nil }
    return Int(self[range.upperBound...].prefix { $0.isASCII && $0.isNumber })
  }

  func wholeNumber(between start: String, and end: String) -> Int? {
    let text = uppercased()
    guard text.hasPrefix(start), text.hasSuffix(end) else { return nil }
    return Int(text.dropFirst(start.count).dropLast(end.count))
  }
}
