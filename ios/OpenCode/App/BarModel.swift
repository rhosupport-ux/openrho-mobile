import ComposableArchitecture
import Foundation

/// The bar's two places of the person's own: cards from Everything, the oldest leaves for a third.
nonisolated enum BarPins {
  static let most = 2

  static func toggled(_ id: String, in pins: [String]) -> [String] {
    if pins.contains(id) { return pins.filter { $0 != id } }
    return Array((pins + [id]).suffix(most))
  }
}

extension SharedKey where Self == AppStorageKey<[String]>.Default {
  static var barPins: Self { Self[.appStorage("bar-pins"), default: []] }
}

/// The way back from a chat to the page it was opened from, for the chat's own header.
nonisolated struct BarBack: Equatable, Sendable {
  /// The chat came from the bar: its header leads back instead of opening the drawer.
  var isShown = false
  var taps = 0
}

extension SharedKey where Self == InMemoryKey<BarBack>.Default {
  static var barBack: Self { Self[.inMemory("bar-back"), default: BarBack()] }
}

/// A card in Everything. Only what a phone can really open stands here.
nonisolated struct FolderCard: Identifiable, Equatable, Sendable {
  nonisolated enum Part: Int, CaseIterable, Sendable {
    case make, apps, yours

    var title: String {
      switch self {
      case .make: "Make things"
      case .apps: "Our apps"
      case .yours: "Yours"
      }
    }
  }

  var id: String
  var name: String
  /// Its drawing in our hand, in the asset catalog.
  var sign: String
  var does: String
  var part: Part
  var picture: String?

  static let all: [FolderCard] = [
    FolderCard(id: "imagine", name: "Images", sign: "s-imagine", does: "Say it, and it is a picture. Three to choose from.", part: .make, picture: "s-imagine-kite-0.webp"),
    FolderCard(id: "search", name: "Search", sign: "s-search", does: "Your agent reads the web and says where it read it.", part: .make),
    FolderCard(id: "voice", name: "Voice", sign: "s-voice", does: "Reads your words aloud, and writes down what you say.", part: .make),
    FolderCard(id: "3d", name: "3D", sign: "s-shaperho", does: "Words or a photo become a part you can print.", part: .make, picture: "made-dragon.webp"),
    FolderCard(id: "vision", name: "Sight", sign: "s-vision", does: "Looks at a picture or a page and tells you what is there.", part: .make, picture: "s-vision-receipt.webp"),
    FolderCard(id: "look", name: "Look around", sign: "p-market", does: "Our tools, the models you can pick and the apps OpenRho works with.", part: .make),
    FolderCard(id: "driverho", name: "DriveRho", sign: "s-driverho", does: "Your agent uses your computer while you watch. You can stop it any time.", part: .apps),
    FolderCard(id: "deskrho", name: "DeskRho", sign: "s-deskrho", does: "Answers your phone when you cannot.", part: .apps),
    FolderCard(id: "reviews", name: "Reviews", sign: "s-reviews", does: "Reads every change before it goes in. Works with GitHub.", part: .apps),
    FolderCard(id: "projects", name: "Projects", sign: "p-folder", does: "The folders your agents work in.", part: .yours),
    FolderCard(id: "terminals", name: "My terminals", sign: "p-running", does: "The command lines on your computers, in your hand.", part: .yours),
    FolderCard(id: "plugins", name: "Plugins", sign: "p-plug", does: "Skills your agents can learn, and the apps they may reach.", part: .yours),
    FolderCard(id: "servers", name: "Servers", sign: "p-servers", does: "The computers this phone can reach.", part: .yours),
    FolderCard(id: "you", name: "You", sign: "s-openrho", does: "Your account, what you do, and how the app looks.", part: .yours),
  ]

  static func card(_ id: String) -> FolderCard? { all.first { $0.id == id } }

  /// What the folder shows: one part, or every card a search finds.
  static func shown(part: Part, query: String, onlyChats: Bool) -> [FolderCard] {
    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let cards = all.filter { !(onlyChats && ($0.id == "terminals" || $0.id == "plugins")) }
    guard !words.isEmpty else { return cards.filter { $0.part == part } }
    return cards.filter { "\($0.name) \($0.does)".localizedCaseInsensitiveContains(words) }
  }
}

/// One chat on a page of the bar.
nonisolated struct BarRow: Identifiable, Equatable, Sendable {
  nonisolated enum Kind: Equatable, Sendable { case needsYou, working, new, quiet }

  var id: String
  var title: String
  var project: String?
  var words: String?
  var time: String
  var updatedAt: Date
  var isPinned: Bool
  var kind: Kind

  /// Home's one or two things that wait: what asks first, then what is new.
  static func waiting(_ rows: [BarRow]) -> [BarRow] {
    Array((rows.filter { $0.kind == .needsYou } + rows.filter { $0.kind == .new }).prefix(2))
  }
}

extension HomeFeature.State {
  /// The chats of one side, newest first; nil means both. A computer without a Chat side lists
  /// everything on either page.
  func barRows(_ wanted: ChatSide?) -> [BarRow] {
    let status = statusSnapshot()
    let hidden = hiddenSessionIDs
    let projects = OpenCodeProject.Lookup(projects)
    let day = DrawerTimestamp.Day(now: .now)
    let isSplit = chatSides.count > 1
    let prefix = server.persistenceID + "|"
    let pinned = Set(pinnedSessionKeys.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    return sessions
      .filter { $0.parentID == nil && !$0.isArchived && !hidden.contains($0.id) }
      .filter { wanted == nil || !isSplit || side(of: $0) == wanted }
      .sorted { $0.updatedAt > $1.updatedAt }
      .map { session in
        let indicator = status.indicator(for: session)
        let kind: BarRow.Kind = switch indicator {
        case .attention: .needsYou
        case .running: .working
        case .unread: .new
        case .none: .quiet
        }
        let isChat = session.agent == ChatSideModel.chatAgent
        return BarRow(
          id: session.id,
          title: session.title,
          project: isChat ? nil : ChatPlace(directory: session.directory, project: projects.resolved(for: session)).folder,
          words: agentState(for: session, indicator: indicator, status: status)?.words,
          time: day.text(for: session.updatedAt),
          updatedAt: session.updatedAt,
          isPinned: pinned.contains(session.id),
          kind: kind
        )
      }
  }
}
