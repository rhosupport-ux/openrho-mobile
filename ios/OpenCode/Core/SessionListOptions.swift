import Sharing

/// How the drawer groups the chats under Pinned and Open.
nonisolated enum SessionListGrouping: String, Codable, CaseIterable, Sendable {
  case none, date, project, server

  var title: String {
    switch self {
    case .none: "None"
    case .date: "Date"
    case .project: "Project"
    case .server: "Computer"
    }
  }
}

extension SessionListGrouping {
  /// What Settings shows as picked: with one computer, Computer is the plain list.
  func shown(savedServers: Int) -> SessionListGrouping {
    self == .server && savedServers < 2 ? .none : self
  }
}

/// Whether the drawer's Session List Options show: the experiment is on, or a
/// second computer is saved. One answer for the list, its other computers'
/// read and Settings.
func sessionListOptionsOn(experimentOn: Bool, savedServers: Int) -> Bool {
  experimentOn || savedServers > 1
}

/// The groupings Settings offers: Computer needs a second saved computer to
/// say anything.
func sessionListGroupingOptions(savedServers: Int) -> [SessionListGrouping] {
  SessionListGrouping.allCases.filter { $0 != .server || savedServers > 1 }
}

extension SharedKey where Self == AppStorageKey<String?> {
  /// The side the drawer last showed: chat or code. Nil until the first look or a press chooses one.
  nonisolated static var chatSide: Self {
    .appStorage("chat-side")
  }
}

extension SharedKey where Self == AppStorageKey<SessionListGrouping>.Default {
  /// By computer until the person picks another; with one computer that is the plain list.
  nonisolated static var sessionListGrouping: Self {
    Self[.appStorage("session-list-grouping"), default: .server]
  }
}

extension SharedKey where Self == AppStorageKey<Bool>.Default {
  /// The drawer keeps opened chats in an Open section.
  nonisolated static var sessionListShowsOpen: Self {
    Self[.appStorage("session-list-shows-open"), default: true]
  }
}

extension SharedKey where Self == FileStorageKey<Set<String>>.Default {
  /// The saved computers (by `persistenceID`) whose chats the drawer leaves out
  /// while another is in use.
  nonisolated static var sessionListHiddenServerIDs: Self {
    Self[.fileStorage(.documentsDirectory.appending(component: "session-list-hidden-servers.json")), default: []]
  }
}

extension SharedKey where Self == FileStorageKey<[String]>.Default {
  /// Chats opened and not closed since, the last opened first, keyed
  /// `serverID|sessionID` as the pins are.
  nonisolated static var openSessionKeys: Self {
    Self[.fileStorage(.documentsDirectory.appending(component: "open-sessions.json")), default: []]
  }
}
