import Foundation

/// A mailbox the person added. Its password is in the Keychain, never here.
public struct PhoneMailbox: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var address: String
  public var host: String
  public var port = MailMaker.port
  var validity = 0
  /// The number of the newest mail read here. Nil before the first look.
  var last: Int?
  /// Why the last look didn't work, in the person's words.
  public var problem: String?

  public init(id: String, address: String, host: String, port: Int = MailMaker.port) {
    self.id = id
    self.address = address
    self.host = host
    self.port = port
  }
}

/// A mail that came in. A stranger wrote `sender` and `subject`; `line` is the model's, never the mail's.
public struct PhoneMailItem: Codable, Equatable, Identifiable, Sendable {
  public var box: String
  public var id: String
  public var sender: String
  public var address: String
  public var subject: String
  public var at: Date
  /// Kept only until the model has read it.
  var words: String?
  /// Nil until a model has sorted it.
  public var matters: Bool?
  public var line: String?
  /// The person knows of it: from a notice, or because it was there when the mailbox was added.
  var told = false
  /// Counted in a notice about mail nobody has sorted yet.
  var counted = false
  /// How often the model was asked about it, kept in the file: the mail it fails on or runs out of time on sinks, it does not stay first.
  var tries: Int?

  public init(box: String, id: String, sender: String, address: String, subject: String, at: Date, words: String? = nil, matters: Bool? = nil, line: String? = nil) {
    self.box = box
    self.id = id
    self.sender = sender
    self.address = address
    self.subject = subject
    self.at = at
    self.words = words
    self.matters = matters
    self.line = line
  }
}

public struct PhoneMail: Codable, Equatable, Sendable {
  public var boxes: [PhoneMailbox] = []
  /// The newest first.
  public var items: [PhoneMailItem] = []
  public var byItself = false
  public var checkedAt: Date?

  public init(boxes: [PhoneMailbox] = [], items: [PhoneMailItem] = [], byItself: Bool = false, checkedAt: Date? = nil) {
    self.boxes = boxes
    self.items = items
    self.byItself = byItself
    self.checkedAt = checkedAt
  }
}

/// What a notice says after a check.
public struct PhoneMailNews: Equatable, Sendable {
  public var matter: [PhoneMailItem]
  public var unsorted: Int
  public var isEmpty: Bool { matter.isEmpty && unsorted == 0 }

  public init(matter: [PhoneMailItem] = [], unsorted: Int = 0) {
    self.matter = matter
    self.unsorted = unsorted
  }
}

public struct PhoneMailProblem: Error, Equatable, Sendable {
  public var words: String
}

/// Where the app passwords lie: the Keychain, and only there. Never in the book's file, a log, an error text or a test's report.
public struct PhoneMailPasswords: Sendable {
  public var read: @Sendable (String) throws -> String?
  public var write: @Sendable (String, String) throws -> Void
  public var remove: @Sendable (String) -> Void

  public init(read: @escaping @Sendable (String) throws -> String?, write: @escaping @Sendable (String, String) throws -> Void, remove: @escaping @Sendable (String) -> Void) {
    self.read = read
    self.write = write
    self.remove = remove
  }
}

/// The mail check on the phone (Android `PhoneMailBook`): fetches what came in and lets the model on
/// the phone sort it. Nothing goes to us or to a computer, and nothing changes in the mailbox.
public actor PhoneMailBook {
  static let first = 20
  static let mostAtOnce = 100
  static let kept = 200

  /// The model's answer to one mail; nil when the phone has no model.
  public typealias Judge = @Sendable (String) async throws -> String?

  private let file: URL
  private let passwords: PhoneMailPasswords
  private let open: @Sendable (String, Int) async throws -> any MailLine
  private let judge: Judge
  private let now: @Sendable () -> Date
  private lazy var mail: PhoneMail = (try? JSONDecoder().decode(PhoneMail.self, from: Data(contentsOf: file))) ?? PhoneMail()
  private var watchers: [UUID: AsyncStream<PhoneMail>.Continuation] = [:]
  private var looking: Task<Void, Never>?

  public init(
    file: URL, passwords: PhoneMailPasswords, open: @escaping @Sendable (String, Int) async throws -> any MailLine,
    judge: @escaping Judge, now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.file = file
    self.passwords = passwords
    self.open = open
    self.judge = judge
    self.now = now
  }

  public func state() -> PhoneMail { mail }

  /// The mailboxes and mails now, and again after each change.
  public func states() -> AsyncStream<PhoneMail> {
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(of: PhoneMail.self, bufferingPolicy: .bufferingNewest(1))
    watchers[id] = continuation
    continuation.onTermination = { _ in Task { await self.forget(id) } }
    continuation.yield(mail)
    return stream
  }

  private func forget(_ id: UUID) { watchers[id] = nil }

  /// Signs in once, so a wrong password is said here and not later. Reads the newest mails without a notice.
  public func add(_ address: String, password: String, host: String, port: Int) async throws {
    let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !mail.boxes.contains(where: { $0.address.lowercased() == address.lowercased() }) else { throw PhoneMailProblem(words: "This mailbox is already here.") }
    let box = PhoneMailbox(id: UUID().uuidString.lowercased(), address: address, host: host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), port: port)
    var secret = password.trimmingCharacters(in: .whitespacesAndNewlines)
    // Makers show an app password in groups with spaces between them; those aren't part of it.
    if MailMaker.at(box.host) != nil { secret.removeAll(where: \.isWhitespace) }
    let fetched: Fetched
    do { fetched = try await fetch(box, secret) } catch let error as CancellationError { throw error } catch { throw PhoneMailProblem(words: said(error, box)) }
    do {
      try passwords.write(box.id, secret)
      try change { mail in
        mail.boxes.append(box)
        mail.take(fetched, for: box.id)
      }
    } catch {
      passwords.remove(box.id)
      throw PhoneMailProblem(words: "Couldn’t save this mailbox on this iPhone. Is there space left?")
    }
  }

  public func remove(_ id: String) throws {
    passwords.remove(id)
    try change { mail in
      mail.boxes.removeAll { $0.id == id }
      mail.items.removeAll { $0.box == id }
      if mail.boxes.isEmpty { mail.byItself = false }
    }
  }

  public func checkByItself(_ on: Bool) throws { try change { $0.byItself = on && !$0.boxes.isEmpty } }

  /// Looks into every mailbox, then sorts what is new. Each step is kept at once, so a check that is
  /// stopped goes on at the next one. A second check waits for the first.
  ///
  /// - Parameter seen: the person looks at the page, so there is nothing to tell them.
  /// - Parameter sorts: false only fetches; what came in stays unsorted.
  public func check(seen: Bool, sorts: Bool = true) async throws -> PhoneMailNews {
    try await alone {
      for box in await self.state().boxes { try await self.look(box) }
      if sorts { try await self.sort() }
    }
    return try tell(seen: seen)
  }

  /// Sorts what is still unsorted, such as the mails that were there before the phone had a model.
  public func sortOnly() async throws { try await alone { try await self.sort() } }

  /// An actor lets a second call in while the first waits for the server; two looks at once would tell the same mail twice.
  private func alone(_ work: @escaping @Sendable () async throws -> Void) async throws {
    while let looking { await looking.value }
    try Task.checkCancellation()
    let running = Task { try await work() }
    looking = Task { _ = try? await running.value }
    defer { looking = nil }
    try await withTaskCancellationHandler { try await running.value } onCancel: { running.cancel() }
  }

  private func look(_ box: PhoneMailbox) async throws {
    do {
      guard let secret = try passwords.read(box.id) else { throw MailError.refused }
      let fetched = try await fetch(box, secret)
      try change { $0.take(fetched, for: box.id) }
    } catch let error as CancellationError {
      throw error
    } catch {
      try Task.checkCancellation()
      let problem = said(error, box)
      try change { mail in
        if let index = mail.boxes.firstIndex(where: { $0.id == box.id }) { mail.boxes[index].problem = problem }
      }
    }
    try change { $0.checkedAt = now() }
  }

  private func sort() async throws {
    var failures = 0
    var asked: Set<String> = []
    while true {
      // Fewest tries first, then newest: a mail the model fails on, or runs out of time on, goes to the back at every look.
      let waiting = mail.items.filter { $0.matters == nil && $0.words != nil && !asked.contains($0.id) }
      guard let item = waiting.min(by: { ($0.tries ?? 0, $1.at) < ($1.tries ?? 0, $0.at) }), let words = item.words else { return }
      asked.insert(item.id)
      try Task.checkCancellation()
      try change { mail in
        guard let index = mail.items.firstIndex(where: { $0.id == item.id }) else { return }
        mail.items[index].tries = (mail.items[index].tries ?? 0) + 1
      }
      let answer: String?
      do {
        answer = try await judge(MailJudge.mail(from: "\(item.sender) <\(item.address)>", subject: item.subject, words: words))
      } catch let error as CancellationError {
        throw error
      } catch {
        // This one mail failed (too long for the model, or the model went away): the next ones still get their turn.
        // Three failures in a row mean the model is gone: the rest waits for the next look.
        try Task.checkCancellation()
        failures += 1
        if failures >= 3 { return }
        continue
      }
      failures = 0
      guard let answer else { return }
      guard let verdict = MailJudge.verdict(answer) else { continue }
      try change { mail in
        guard let index = mail.items.firstIndex(where: { $0.id == item.id }) else { return }
        mail.items[index].words = nil
        mail.items[index].matters = verdict.matters
        mail.items[index].line = verdict.line.isEmpty ? nil : verdict.line
      }
    }
  }

  /// What the person doesn't know yet; after this they do. A look that iOS cut short still tells what it found.
  public func tell(seen: Bool = false) throws -> PhoneMailNews {
    let new = mail.items.filter { !$0.told }
    let news = PhoneMailNews(matter: new.filter { $0.matters == true }, unsorted: new.count { $0.matters == nil && !$0.counted })
    try change { mail in
      for index in mail.items.indices {
        if seen || mail.items[index].matters != nil { mail.items[index].told = true }
        if mail.items[index].matters == nil { mail.items[index].counted = true }
      }
    }
    return seen ? PhoneMailNews() : news
  }

  // MARK: The mailbox

  fileprivate struct Fetched: Sendable {
    var validity: Int
    var last: Int
    var mails: [PhoneMailItem]
    var first: Bool
  }

  private func fetch(_ box: PhoneMailbox, _ secret: String) async throws -> Fetched {
    let line = try await open(box.host, box.port)
    defer { line.close() }
    // A wait for the server ends only when its connection does, so cancelling closes it.
    return try await withTaskCancellationHandler {
      let reader = MailReader(line)
      try await reader.greet()
      try await reader.logIn(box.address, secret)
      let inbox = try await reader.openInbox()
      // The first look, or a server that numbers its mails anew: only the newest, and no notice for them.
      let first = box.last == nil || box.validity != inbox.validity
      let raw: [RawMail]
      if first {
        raw = try await reader.newest(Self.first, in: inbox)
      } else {
        // After weeks without a look the oldest come first; the next look goes on from there.
        raw = try await reader.mails(Array(reader.after(box.last ?? 0).prefix(Self.mostAtOnce)))
      }
      await reader.bye()
      let mails = raw.map { mail in
        let text = MailText(mail.bytes)
        var item = PhoneMailItem(
          box: box.id, id: "\(box.id)/\(inbox.validity)/\(mail.uid)", sender: text.sender, address: text.address,
          subject: text.subject, at: text.at ?? now(), words: text.words
        )
        item.told = first
        return item
      }
      return Fetched(validity: inbox.validity, last: raw.map(\.uid).max() ?? (first ? 0 : box.last ?? 0), mails: mails, first: first)
    } onCancel: { line.close() }
  }

  private func said(_ error: any Error, _ box: PhoneMailbox) -> String {
    let maker = MailMaker.at(box.host)
    return switch error as? MailError {
    case .refused:
      maker.map {
        $0.appPassword
          ? "\($0.name) didn’t take it. It wants an app password, not the one you sign in with."
          : "\($0.name) didn’t take it. Check your password, and that its mail settings let other programs read your mail."
      } ?? "The server didn’t take this address and password. Some companies want an app password."
    case .noPasswords: "\(maker?.name ?? box.host) only lets apps in through its own sign-in page. That doesn’t work here yet."
    case .notMail: "\(box.host) didn’t answer like a mail server. Check the server’s name."
    case .notSafe: "\(box.host) couldn’t prove who it is, so your password wasn’t sent."
    // A company's server is always there, so a name nobody knows means there is no internet.
    case .noServer: maker == nil ? "There’s no server called \(box.host). Check its name, and your internet." : "This iPhone has no internet right now."
    case .silent: "\(box.host) didn’t answer. Try again in a while."
    case .brokeOff, nil: "The line to \(box.host) broke off. Try again."
    }
  }

  // MARK: The file

  private func change(_ edit: (inout PhoneMail) -> Void) throws {
    var next = mail
    edit(&next)
    guard next != mail else { return }
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    #if os(iOS)
      try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      var file = file
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try file.setResourceValues(values)
    #else
      try JSONEncoder().encode(next).write(to: file, options: .atomic)
    #endif
    mail = next
    for watcher in watchers.values { watcher.yield(next) }
  }
}

private extension PhoneMail {
  mutating func take(_ fetched: PhoneMailBook.Fetched, for id: String) {
    // Removed while the server was still answering: nothing of it stays.
    guard let index = boxes.firstIndex(where: { $0.id == id }) else { return }
    boxes[index].validity = fetched.validity
    boxes[index].last = fetched.last
    boxes[index].problem = nil
    // The numbers are new, so the ones from before would stand here twice.
    if fetched.first { items.removeAll { $0.box == id } }
    let known = Set(items.map(\.id))
    items = Array((items + fetched.mails.filter { !known.contains($0.id) }).sorted { $0.at > $1.at }.prefix(PhoneMailBook.kept))
  }
}
