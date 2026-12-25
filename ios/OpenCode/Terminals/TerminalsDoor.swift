import AppIntents
import ComposableArchitecture
import SwiftUI

/// The terminals stand open over everything while this is set: from the drawer, a notification or an icon on the
/// Home Screen. Android: HomeTerminals in HomeView.kt.
nonisolated struct TerminalsDoor: Equatable, Sendable {
  /// One terminal from outside the page, until the page has taken it.
  struct Wanted: Equatable, Sendable {
    /// `SessionDirectory.serverKey(for:)` of its computer.
    var server: String
    /// The `key` of its tile.
    var key: String
  }

  var wanted: Wanted?
}

extension SharedKey where Self == InMemoryKey<TerminalsDoor?> {
  static var terminalsDoor: Self { .inMemory("terminals-door") }
}

/// What the terminals were called when the page last listed them, by `ScopedID`: for the Shortcuts app, which asks
/// while OpenRho is shut. Names only.
extension SharedKey where Self == AppStorageKey<[String: String]>.Default {
  static var knownTerminals: Self { Self[.appStorage("terminals-known"), default: [:]] }
}

struct TerminalsCover: ViewModifier {
  let current: OpenCodeServer?
  let onlyChats: Bool
  @Shared(.terminalsDoor) private var door
  @Shared(.savedServers) private var savedServers

  func body(content: Content) -> some View {
    content.fullScreenCover(
      isPresented: Binding(get: { door != nil }, set: { shown in if !shown { $door.withLock { $0 = nil } } })
    ) {
      TerminalsView(
        current: current,
        saved: savedServers.filter { !$0.isThisPhone && !(onlyChats && $0.persistenceID == current?.persistenceID) }
      ) { $door.withLock { $0 = nil } }
    }
  }
}

// MARK: The Home Screen

/// One of the person's own terminals, for the Shortcuts app: Add to Home Screen there makes an icon of it.
nonisolated struct TerminalEntity: AppEntity {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Terminal"
  static let defaultQuery = TerminalQuery()

  /// `<serverKey>:<key>`.
  var id: String
  var name: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(title: "\(name)", image: .init(systemName: "terminal"))
  }

  var action: SystemAction? {
    ScopedID(id).map { SystemAction(destination: .terminal(server: $0.serverKey, key: $0.id)) }
  }
}

nonisolated struct TerminalQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [TerminalEntity] {
    let known = await Self.known()
    // One that isn't open now keeps its icon: its key opens it when it is back.
    return identifiers.map { id in known.first { $0.id == id } ?? TerminalEntity(id: id, name: "Terminal") }
  }

  func entities(matching string: String) async throws -> [TerminalEntity] {
    await Self.known().filter { $0.name.localizedStandardContains(string) }
  }

  func suggestedEntities() async throws -> [TerminalEntity] { await Self.known() }

  @MainActor private static func known() -> [TerminalEntity] {
    @Shared(.knownTerminals) var known
    return known.map { TerminalEntity(id: $0.key, name: $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
}

struct OpenTerminalIntent: OpenIntent {
  static let title: LocalizedStringResource = "Open Terminal"
  static let description = IntentDescription("Opens one of your own terminals in OpenRho.")
  static let supportedModes: IntentModes = .foreground

  @Parameter(title: "Terminal")
  var target: TerminalEntity

  init() {}

  func perform() async throws -> some IntentResult {
    if let action = target.action { SystemActionInbox.shared.post(action) }
    return .result()
  }
}
