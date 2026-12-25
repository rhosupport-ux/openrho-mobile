import Foundation
@testable import PhoneMail

/// A small IMAP server that speaks over memory. Any command that isn't one of the reading ones is kept in `forbidden`.
actor TinyMailServer {
  struct Mail { var uid: Int, bytes: [UInt8] }

  var mails: [Mail] = []
  var commands: [String] = []
  var forbidden: [String] = []
  var validity = 7
  var noPasswords = false
  var hangsUpAtFetch = false
  var saysNothing = false
  var announces: Int?
  var greeting = "* OK ready"
  let user = "me@example.com"
  let password: String

  init(password: String = "abcd efgh") { self.password = password }

  func set(_ change: @Sendable (isolated TinyMailServer) -> Void) { change(self) }

  func put(_ uid: Int, _ from: String, _ subject: String, _ body: String) {
    let minute = String(format: "%02d", uid % 60)
    mails.append(Mail(uid: uid, bytes: Array("From: \(from)\r\nSubject: \(subject)\r\nDate: Thu, 24 Dec 2026 10:\(minute):00 +0000\r\n\r\n\(body)\r\n".utf8)))
  }

  nonisolated func open() -> any MailLine { Line(server: self) }

  /// What the server answers to a whole command. Nil: it hangs up.
  fileprivate func answer(_ text: String, words: [String]) -> [UInt8]? {
    let tag = String(text.prefix { $0 != " " }), command = String(text.dropFirst(tag.count + 1))
    commands.append(command.hasPrefix("LOGIN ") ? "LOGIN" : command)
    var out: [UInt8] = []
    func say(_ line: String) { out += Array("\(line)\r\n".utf8) }
    if command == "CAPABILITY" {
      say("* CAPABILITY IMAP4rev1\(noPasswords ? " LOGINDISABLED" : "")")
    } else if command.hasPrefix("LOGIN ") {
      guard words == [user, password] else {
        say("\(tag) NO [AUTHENTICATIONFAILED] \(user) is wrong")
        return out
      }
    } else if command == "EXAMINE INBOX" {
      say("* FLAGS (\\Seen)")
      say("* \(mails.count) EXISTS")
      say("* OK [UIDVALIDITY \(validity)] numbers")
    } else if command.hasPrefix("UID SEARCH UID "), let from = Int(command.dropFirst(15).dropLast(2)) {
      // As the standard has it, the last mail always belongs to "n:*".
      let found = mails.filter { $0.uid >= from }
      say("* SEARCH \((found.isEmpty ? Array(mails.suffix(1)) : found).map { "\($0.uid)" }.joined(separator: " "))")
    } else if command.hasPrefix("UID FETCH ") || command.hasPrefix("FETCH ") {
      if hangsUpAtFetch { return nil }
      if !command.hasSuffix("(UID BODY.PEEK[]<0.65536>)") { forbidden.append(command) }
      let byUID = command.hasPrefix("UID"), which = command.split(separator: " ")[byUID ? 2 : 1]
      for (index, mail) in mails.enumerated() {
        let range = which.split(separator: ":").compactMap { Int($0) }
        guard byUID ? which.split(separator: ",").contains("\(mail.uid)") : (range[0]...range[1]).contains(index + 1) else { continue }
        let part = mail.bytes.prefix(65_536)
        // Two orders are allowed; real servers use both.
        let before = mail.uid.isMultiple(of: 2) ? "UID \(mail.uid) " : ""
        say("* \(index + 1) FETCH (\(before)BODY[]<0> {\(announces ?? part.count)}")
        out += part
        say(before.isEmpty ? " UID \(mail.uid))" : ")")
      }
    } else if command == "LOGOUT" {
      say("* BYE")
    } else {
      forbidden.append(command)
      say("\(tag) BAD")
      return out
    }
    say("\(tag) OK done")
    return out
  }

  /// One connection. Hands its answers out in small pieces, as a network does.
  private actor Line: MailLine {
    private let server: TinyMailServer
    private var got: [UInt8] = []
    private var out: [UInt8]?
    private var head = "", words: [String] = [], block: Int?
    private var ended = false

    init(server: TinyMailServer) { self.server = server }

    func send(_ data: Data) async throws {
      got += data
      while true {
        if let size = block {
          guard got.count >= size else { return }
          words.append(String(decoding: got.prefix(size), as: UTF8.self))
          got.removeFirst(size)
          block = nil
        }
        guard let end = got.firstRange(of: Array("\r\n".utf8)) else { return }
        let line = String(decoding: got[..<end.lowerBound], as: UTF8.self)
        got.removeSubrange(..<end.upperBound)
        for piece in line.split(separator: "\"", omittingEmptySubsequences: false).enumerated() where piece.offset % 2 == 1 { words.append(String(piece.element)) }
        head += line
        if line.hasSuffix("}"), let open = line.lastIndex(of: "{"), let size = Int(line[line.index(after: open)...].dropLast()) {
          block = size
          out = (out ?? []) + Array("+ go on\r\n".utf8)
          continue
        }
        if let answer = await server.answer(head, words: words) { out = (out ?? []) + answer } else { ended = true }
        head = ""
        words = []
      }
    }

    func receive() async throws -> Data? {
      if out == nil { out = Array("\(await server.greeting)\r\n".utf8) }
      while out?.isEmpty == true {
        if ended { return nil }
        // Nothing to say: a real server is silent until the connection ends.
        try await Task.sleep(for: .milliseconds(5))
      }
      let piece = out!.prefix(out!.count > 5_000 ? 4_096 : 7)
      out!.removeFirst(piece.count)
      return Data(piece)
    }

    nonisolated func close() { Task { await end() } }
    private func end() { ended = true }
  }
}
