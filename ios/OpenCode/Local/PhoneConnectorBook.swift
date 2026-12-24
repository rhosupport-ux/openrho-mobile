import Foundation
import PhoneConnectors
import PhoneModels
import Security
import Synchronization

/// A connector the person added for the models on this iPhone.
nonisolated struct PhoneConnectorCard: Codable, Equatable, Identifiable, Sendable {
  static let ours = URL(string: "https://api.rhobear.ai/mcp")!

  var id: String
  var name: String
  var address: URL
  /// As the server described them last. A chat starts from these, without asking the server.
  var tools: [PhoneConnectorTool]
  /// The tools a chat gets, by name.
  var on: Set<String> = []
  /// The person pasted a key; without one the server’s own sign-in is used.
  var hasKey = false

  var isOurs: Bool { address == Self.ours }
}

/// Why something with a connector didn’t work, in words that say what to do.
nonisolated struct PhoneConnectorProblem: Error, Equatable, Sendable {
  var words: String

  init(_ words: String) { self.words = words }

  init(_ error: any Error) {
    words = switch error {
    case let problem as PhoneConnectorProblem: problem.words
    case is CancellationError, PhoneConnectorError.signInClosed: "The sign-in was closed, so nothing changed. Tap again when you’re ready."
    case PhoneConnectorError.keyNeeded, PhoneConnectorError.signInNeeded: "Signing in here didn’t work. If the connector’s maker gave you a key, paste it and try again."
    case PhoneConnectorError.noAnswer: "Nothing answered at this address. Check it, and that the iPhone is on the internet."
    default: "This address answers, but not like a connector. Check it with whoever gave it to you."
    }
  }
}

/// How the book reaches a server. Tests give their own.
nonisolated struct PhoneConnectorReach: Sendable {
  /// All tools of the server. Opens the server’s sign-in page when it wants one.
  var list: @Sendable (PhoneConnectorCard) async throws -> [PhoneConnectorTool]
  /// A tool for a chat, under the name the model calls it.
  var tool: @Sendable (PhoneConnectorCard, PhoneConnectorTool, String) -> PhoneTool
  /// Signs out on this iPhone.
  var forget: @Sendable (PhoneConnectorCard) async -> Void
}

/// The person’s connectors and which tools are on, in one file. Keys and sign-ins are in the Keychain.
actor PhoneConnectorBook {
  /// With more tools a small model picks the wrong one: Qwen3.5 0.8B went from 18 to 13 of 20 between 8 and 16.
  static let mostTools = 8

  private let file: URL
  private let keys: KeychainStorage
  private let reach: PhoneConnectorReach
  private let changed: @Sendable () async -> Void
  private lazy var cards: [PhoneConnectorCard] = (try? JSONDecoder().decode([PhoneConnectorCard].self, from: Data(contentsOf: file))) ?? []

  /// - Parameter changed: the chats’ tools are other ones now.
  init(file: URL, keys: KeychainStorage, reach: PhoneConnectorReach, changed: @escaping @Sendable () async -> Void) {
    self.file = file
    self.keys = keys
    self.reach = reach
    self.changed = changed
  }

  func all() -> [PhoneConnectorCard] { cards }

  /// What a chat gets: at most `mostTools`, each under a name of its own.
  func tools() -> [PhoneTool] {
    var names: Set<String> = []
    return cards.flatMap { card in card.tools.filter { card.on.contains($0.name) }.map { (card, $0) } }.prefix(Self.mostTools).map { card, tool in
      var name = tool.name, count = 1
      while !names.insert(name).inserted {
        count += 1
        name = "\(tool.name)_\(count)"
      }
      return reach.tool(card, tool, name)
    }
  }

  func add(_ text: String, key: String) async throws {
    let address = try Self.address(text)
    guard !cards.contains(where: { $0.address == address }) else { throw PhoneConnectorProblem("This connector is already here.") }
    var card = PhoneConnectorCard(id: UUID().uuidString.lowercased(), name: Self.name(address), address: address, tools: [], hasKey: !key.isEmpty)
    if card.hasKey { try keys.write(Data(key.utf8), for: card.id) }
    do {
      card.tools = try await reach.list(card)
      guard !card.tools.isEmpty else { throw PhoneConnectorProblem("This connector has no tools yet.") }
      // A few tools are on at once. Of many, the person picks: the model can only keep a few apart.
      if card.tools.count <= room { card.on = Set(card.tools.map(\.name)) }
      try await save(cards + [card])
    } catch {
      await forget(card)
      throw error
    }
  }

  private func forget(_ card: PhoneConnectorCard) async {
    keys.remove(card.id)
    await reach.forget(card)
  }

  /// Asks the server again, and signs in again if it wants that. New tools start switched off.
  func renew(_ id: String) async throws {
    guard let card = cards.first(where: { $0.id == id }) else { return }
    let tools = try await reach.list(card)
    // Meanwhile the person may have switched a tool or removed the connector.
    guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
    var all = cards
    all[index].tools = tools
    all[index].on.formIntersection(tools.map(\.name))
    try await save(all)
  }

  func turn(_ tool: String, on: Bool, in id: String) async throws {
    guard let index = cards.firstIndex(where: { $0.id == id }), cards[index].on.contains(tool) != on else { return }
    if on, room == 0 {
      throw PhoneConnectorProblem("\(Self.mostTools) tools are on, and a model on a phone can’t keep more apart. Turn one off first.")
    }
    var all = cards
    if on { all[index].on.insert(tool) } else { all[index].on.remove(tool) }
    try await save(all)
  }

  func remove(_ id: String) async throws {
    guard let card = cards.first(where: { $0.id == id }) else { return }
    try await save(cards.filter { $0.id != id })
    await forget(card)
  }

  private var room: Int { max(0, Self.mostTools - cards.reduce(0) { $0 + $1.on.count }) }

  private func save(_ all: [PhoneConnectorCard]) async throws {
    do {
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(all).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    } catch { throw PhoneConnectorProblem("The iPhone couldn’t save this. Check that it has space left.") }
    cards = all
    await changed()
  }

  static func address(_ text: String) throws -> URL {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var parts = URLComponents(string: text.contains("://") ? text : "https://" + text),
          ["https", "http"].contains(parts.scheme?.lowercased()), let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil
    else { throw PhoneConnectorProblem("This isn’t an address. It looks like https://example.com/mcp.") }
    parts.scheme = parts.scheme?.lowercased()
    parts.host = host.lowercased()
    parts.fragment = nil
    guard let address = parts.url else { throw PhoneConnectorProblem("This isn’t an address. It looks like https://example.com/mcp.") }
    return address
  }

  static func name(_ address: URL) -> String {
    if address == PhoneConnectorCard.ours { return "RHOBEAR" }
    var name = address.host ?? address.absoluteString
    for start in ["www.", "mcp.", "api."] where name.hasPrefix(start) && name.dropFirst(start.count).contains(".") { name.removeFirst(start.count) }
    return name
  }
}

nonisolated extension PhoneConnectorReach {
  static func live(keys: KeychainStorage) -> Self {
    let lines = Lines()
    @Sendable func connector(_ card: PhoneConnectorCard, returnsTo: URL? = nil, page: PhoneSignIn.Page? = nil) -> PhoneConnector {
      var signIn = PhoneSignIn(keptAs: keptAs(card), page: page)
      if let returnsTo { signIn = PhoneSignIn(keptAs: keptAs(card), returnsTo: returnsTo, page: page) }
      return PhoneConnector(
        address: card.address, appName: "OpenRho", appVersion: AppVersion.current.version, trusted: card.isOurs, signIn: card.hasKey ? nil : signIn
      ) {
        guard card.hasKey, let key = try keys.read(for: card.id) else { return [:] }
        return ["Authorization": "Bearer " + String(decoding: key, as: UTF8.self)]
      }
    }
    return Self(
      list: { card in
        let door = try await SignInReturn()
        defer { door.close() }
        let line = connector(card, returnsTo: door.address) { page, _ in try await door.show(page) }
        do {
          let tools = try await line.list()
          await line.close()
          await lines.drop(card.id)
          return tools
        } catch {
          await line.close()
          throw error
        }
      },
      tool: { card, tool, name in lines.line(card.id) { connector(card) }.tool(tool, as: name) },
      forget: { card in
        await lines.drop(card.id)
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: keptAs(card)] as CFDictionary)
      }
    )
  }

  private static func keptAs(_ card: PhoneConnectorCard) -> String { "\(OpenRhoIdentity.keychainService).connector.\(card.id)" }
}

/// The open connections of the chats, one for each connector.
nonisolated private final class Lines: Sendable {
  private let open = Mutex<[String: PhoneConnector]>([:])

  func line(_ id: String, _ make: () -> PhoneConnector) -> PhoneConnector {
    open.withLock { open in
      if let line = open[id] { return line }
      let line = make()
      open[id] = line
      return line
    }
  }

  func drop(_ id: String) async { await open.withLock { $0.removeValue(forKey: id) }?.close() }
}
