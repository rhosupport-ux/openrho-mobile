import Foundation
import PhoneConnectors
import PhoneLibrary
import PhoneMail
import PhoneModels
import Sharing
import UIKit

/// The iPhone as one more computer: its model files, its chats and the model that answers.
///
/// It stands in the server list only while it can answer: from the first model that is ready
/// until the last one is deleted.
nonisolated enum ThisPhone {
  static let providerID = "this-phone"
  static let appleID = "apple"

  /// The app's own folder. The folder shared with our other apps needs an App Group first.
  private static let home = URL.applicationSupportDirectory.appending(path: "ThisPhone", directoryHint: .isDirectory)
  static let models = home.appending(path: "Models", directoryHint: .isDirectory)
  /// The only downloader of the app: iOS allows one for each background identifier.
  static let downloads = PhoneLibraryLiveSession(folder: models)

  static let library = PhoneLibrary(folder: models, session: downloads)
  static let server = LocalServer(folder: home.appending(path: "Chats", directoryHint: .isDirectory)) { model, history, always, ask in
    try await talk(model, history, always, ask)
  }

  private static let connectorKeys = KeychainStorage.deviceOnly(service: "\(OpenRhoIdentity.keychainService).connector-keys", accessGroup: nil)
  static let connectors = PhoneConnectorBook(
    file: home.appending(path: "Connectors.json"), keys: connectorKeys, reach: .live(keys: connectorKeys), changed: { await server.toolsChanged() }
  )

  private static let mailPasswords = KeychainStorage.deviceOnly(service: "\(OpenRhoIdentity.keychainService).mail-passwords", accessGroup: nil)
  static let mail = PhoneMailBook(
    file: home.appending(path: "Mail.json"),
    passwords: PhoneMailPasswords(
      read: { try mailPasswords.read(for: $0).map { String(decoding: $0, as: UTF8.self) } },
      write: { try mailPasswords.write(Data($1.utf8), for: $0) },
      remove: { mailPasswords.remove($0) }
    ),
    open: { try await SecureLine.open($0, $1) },
    judge: { try await sorter.judge($0) }
  )

  /// Only models that passed our twenty questions get tools. The list in the app decides, not the note beside the file.
  static func usesTools(_ card: PhoneModelCard) -> Bool { PhoneModelCard.picked.first { $0.sha256 == card.sha256 }?.usesTools == true }

  // MARK: Which model answers

  /// The model picked in Settings, by its file's hash, or Apple's.
  static var inUse: String? { UserDefaults.standard.string(forKey: "phone-model-in-use") }

  static func use(_ id: String?) async {
    UserDefaults.standard.set(id, forKey: "phone-model-in-use")
    await server.letGo()
    await start()
    await list(canAnswer: await canAnswer)
  }

  @Sendable static func catalog() async -> OpenCodeModelCatalog {
    var models = await library.chatModels().map {
      OpenCodeModel(modelID: $0.sha256, providerID: providerID, name: $0.name, providerName: "This iPhone")
    }
    if LoadedPhoneModel.apple() != nil {
      models.append(OpenCodeModel(modelID: appleID, providerID: providerID, name: "Apple Intelligence", providerName: "This iPhone"))
    }
    let picked = inUse
    return OpenCodeModelCatalog(models: models, defaultModel: models.first { $0.modelID == picked } ?? models.first)
  }

  private static func talk(
    _ model: OpenCodeModelRef?, _ history: [PhoneMessage], _ always: Set<String>, _ ask: @escaping PhoneChat.Ask
  ) async throws -> LocalServer.Talk {
    await sorter.letGo()
    let files = await library.chatModels()
    let wanted = model?.id ?? inUse
    let loaded: LoadedPhoneModel
    var prefill: String?
    var tools: [PhoneTool] = []
    if let card = files.first(where: { $0.sha256 == wanted }) ?? (wanted == nil ? files.first : nil), let file = await library.path(card) {
      loaded = LoadedPhoneModel(file: file)
      if usesTools(card) { tools = await connectors.tools() }
      prefill = noThought(card)
    } else if wanted == nil || wanted == appleID, let apple = LoadedPhoneModel.apple() {
      loaded = apple
    } else {
      throw OpenCodeClientError(message: files.isEmpty
        ? "There is no model on this iPhone. Get one in Settings, Models on this iPhone."
        : "This chat’s model is no longer on this iPhone. Pick another one.")
    }
    let chat = try PhoneChat(model: loaded, instructions: instructions(hasTools: !tools.isEmpty), history: history, tools: tools, always: always, prefill: prefill, ask: ask)
    return { chat.send($0) }
  }

  /// Qwen thinks for minutes on a phone unless its answer starts after an empty thought.
  private static func noThought(_ card: PhoneModelCard) -> String? {
    card.name.lowercased().contains("qwen") ? "<think>\n\n</think>\n\n" : nil
  }

  // MARK: The mail

  /// Looks for new mail and sorts it. The model leaves memory when it is done.
  static func checkMail(seen: Bool, sorts: Bool = true) async throws -> PhoneMailNews {
    defer { Task { await sorter.letGo() } }
    return try await mail.check(seen: seen, sorts: sorts)
  }

  static func sortMail() async throws {
    defer { Task { await sorter.letGo() } }
    try await mail.sortOnly()
  }

  /// Apple's own model isn't asked: it was never measured on mails.
  private static let sorter = PhoneMailSorter {
    let files = await library.chatModels()
    guard let card = files.first(where: { $0.sha256 == inUse }) ?? files.first, let file = await library.path(card) else { return nil }
    // Two models at once don't fit into a phone. A chat that is answering goes first; the mail waits for the next look.
    guard await server.makeRoom() else { throw PhoneChatError.noAnswer }
    // iOS refuses the graphics chip to an app that isn't on screen.
    let onScreen = await UIApplication.shared.applicationState != .background
    return .init(model: LoadedPhoneModel(file: file, engine: onScreen ? .graphics : .processor), prefill: noThought(card) ?? "", stopsOffScreen: onScreen)
  }

  private static func instructions(hasTools: Bool) -> String {
    """
    You are a helpful assistant. You run on the person’s iPhone, \(hasTools ? "and reach the internet only through your tools" : "without internet"). Answer in the language they write in, \
    in short plain sentences. If you don’t know something, say so. Today is \(Date.now.formatted(date: .complete, time: .omitted)).
    """
  }

  // MARK: The row in the server list

  private static var canAnswer: Bool {
    get async {
      if await !library.chatModels().isEmpty { return true }
      return inUse == appleID && LoadedPhoneModel.apple() != nil
    }
  }

  /// At launch: nothing is read or started for a person who never opened the page.
  @MainActor static func startIfUsed() {
    if inUse != nil || FileManager.default.fileExists(atPath: models.path) { start() }
  }

  @MainActor private static var following: Task<Void, Never>?

  /// Follows the model files, so the list is right whoever changes them. More than one call does nothing.
  @MainActor static func start() {
    guard following == nil else { return }
    _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
      Task {
        await server.leftTheScreen()
        await sorter.leftTheScreen()
      }
    }
    following = Task {
      for await _ in await library.states() { list(canAnswer: await canAnswer) }
    }
  }

  @MainActor private static func list(canAnswer: Bool) {
    @Shared(.savedServers) var servers
    @Shared(.savedServer) var current
    let listed = servers.contains(where: \.isThisPhone)
    if canAnswer, !listed { $servers.withLock { $0.append(.thisPhone) } }
    // The one in use stays until the person switches: its chats are still there to read.
    if !canAnswer, listed, current?.isThisPhone != true { $servers.withLock { $0.removeAll(where: \.isThisPhone) } }
  }
}
