import SwiftUI
import UIKit

/// What the drawer's collection view shows, built from Home's state in one
/// pass. Cells get these values, never a store.
nonisolated enum DrawerListSection: Hashable, Sendable {
  case top, pinned, recents
}

nonisolated enum DrawerListItem: Hashable, Sendable {
  case catchUp
  case whatsNew
  case deletionError
  case header(DrawerSectionHeaderKind)
  case session(String)
  case empty
  /// Under the last row while more sessions can be read (`DrawerListFooter`).
  case footer
  /// After every row is read: opens the Archived page.
  case archived
  /// Server Flow: a row's place while the server picked answers.
  case ghost(Int)
  /// Server Flow: a switch went back on its own.
  case serverNote
  /// Session List Options: a computer's name over its chats, while the list groups by Computer.
  case computerHeader(serverID: String, name: String)
  /// Session List Options: a project's name over its chats, while the list groups by Project.
  case projectHeader(projectID: String, name: String)

  nonisolated var isSession: Bool {
    if case .session = self { return true }
    return false
  }

  nonisolated var isGhost: Bool {
    if case .ghost = self { return true }
    return false
  }
}

/// How a drawer list snapshot update transitions on screen.
nonisolated enum DrawerListTransition: Equatable, Sendable {
  /// Snap the snapshot in place (`animatingDifferences: false`).
  case none
  /// Title Leads server swap (`swapRows(from:snapshot)`).
  case serverSwap
  /// Server arrival or ghost-to-live cross-fade (`Motion.swap.crossDissolve`).
  case swapCrossDissolve
  /// Reduce Motion structural cross-fade (`Motion.reduced.crossDissolve`).
  case reducedCrossDissolve
  /// Smooth structural reorder, insert, or delete (`Motion.layout.animate`).
  case animate
}

/// The structural slice of `DrawerListModel` used to pick a `DrawerListTransition`.
nonisolated struct DrawerListStructure: Equatable, Sendable {
  var sections: [DrawerListSection: [DrawerListItem]] = [:]
  var serverID = ""
  var search = ""
  var footer: DrawerListFooter?
}

/// One session row, compared to decide which cells to reconfigure.
struct DrawerListRow: Equatable {
  var session: OpenCodeSession
  var isPinnedSection: Bool
  var selected: Bool
  var indicator: HomeFeature.State.Indicator
  /// Its symbol and words under the title; nil when not known.
  var state: AgentState? = nil
  /// The chat's model, after the state; nil when the computer hasn't said.
  var model: String? = nil
  /// What became of the work it pushed; nil without any.
  var sign: PushedSign? = nil
  var muted: Bool
  /// Hidden from the list; it shows only in search results.
  var hidden = false
  /// The computer lets in only single chats: none is archived or deleted from here.
  var onlyChats = false
  var unread: Bool
  var isLifted: Bool
  var time: String
  var project: OpenCodeProject?
  var server: OpenCodeServer
  var reducedMotion: Bool
  var increasedContrast: Bool
  var style: DrawerListStyle
  /// Session List Options: the chat runs on another saved computer, which a tap switches to.
  var remote = false
  /// Session List Options: the computer's name, while the list holds several computers' chats.
  var serverName: String? = nil
  /// Session List Options: the row is in Open, with its Close.
  var closable = false

  /// The project its square shows. A Chat chat has a folder of its own that says nothing: no square.
  var shownProject: OpenCodeProject? { session.agent == ChatSideModel.chatAgent ? nil : project }

  /// The row's project among every listed computer's.
  var groupID: String? {
    guard let project else { return nil }
    return remote ? server.persistenceID + "|" + project.id : project.id
  }

  /// The small line under the title: what it does, who started it, its model and computer, what became of its work, as on the desktop.
  /// In a narrow row the end gives way first.
  var detail: String? {
    let parts = [stateWords, place, startedBy, model, serverName, sign?.title].compactMap(\.self)
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// The folder it runs in; nothing for a Chat chat.
  private var place: String? {
    guard session.agent != ChatSideModel.chatAgent else { return nil }
    return ChatPlace(directory: session.directory, project: project).folder
  }

  private var startedBy: String? { session.startedBy.map { "Started by \($0)" } }

  /// The sign says the same as "Merged" or "Pull request open", only more exactly, and more than "Not known".
  private var stateWords: String? {
    guard let state else { return nil }
    let saidBySign = state.name == .merged || state.name == .pullRequestOpen || state.name == .unknown
    return sign != nil && saidBySign ? nil : state.words
  }

  var accessibilityValue: String {
    var parts: [String] = []
    if isPinnedSection { parts.append("Pinned") }
    if muted { parts.append("Muted") }
    if hidden { parts.append("Hidden") }
    if let stateWords { parts.append(stateWords) }
    if let place { parts.append(place) }
    if let startedBy { parts.append(startedBy) }
    if let model { parts.append(model) }
    if let serverName { parts.append(serverName) }
    if let sign { parts.append(sign.title) }
    if indicator == .unread { parts.append("Unread") }
    if !time.isEmpty { parts.append(time) }
    return parts.joined(separator: ", ")
  }
}

/// A session row's tunables.
struct DrawerRowStyleSnapshot: Equatable {
  var rowGap: CGFloat = DrawerTunables.rowGap.value
  var selection: DrawerSelectionStyle = DrawerTunables.selection.value
  var selectionOpacity: Double = DrawerTunables.selectionOpacity.value
  var projectIconGap: CGFloat = DrawerTunables.projectIconGap.value
  var projectIconSize: CGFloat = DrawerTunables.projectIconSize.value
  var projectTile = DrawerProjectTileStyle()
  var rowFont: DrawerTextStyle = DrawerTunables.rowFont.value
  var titleFade: CGFloat = DrawerTunables.titleFade.value
  var statusGap: CGFloat = DrawerTunables.statusGap.value
  var revealFadeRamp: CGFloat = DrawerTunables.revealFadeRamp.value
  /// Multiple Windows (iPad): rows drag out into windows of their own.
  var opensWindows: Bool = SceneWindows.isSupported
}

/// Every tunable the list draws with, snapshotted once per update so cells
/// never read `TuningStore` while scrolling.
struct DrawerListStyle: Equatable {
  var row = DrawerRowStyleSnapshot()
  var rowHeight = DrawerMetrics.rowHeight
  var rowEdge = DrawerMetrics.rowEdge
  var textInset = DrawerMetrics.textInset
  var trailingInset = DrawerMetrics.trailingInset
  var cornerRadius = DrawerMetrics.rowCornerRadius
  var unreadWeight = DrawerTunables.unreadWeight.value
  var readWeight = DrawerTunables.readWeight.value
  var readOpacity = DrawerTunables.readOpacity.value
  var unreadTone = DrawerTunables.unreadTone.value
  var sectionBreak = DrawerTunables.sectionBreak.value
  var sectionAbove = DrawerTunables.sectionAbove.value
  var sectionHeight = DrawerTunables.sectionHeight.value
  var sectionBelow = DrawerTunables.sectionBelow.value
  var sectionGap = DrawerTunables.sectionGap.value
  var sectionFont = DrawerTunables.sectionFont.value
  var sectionTone = DrawerTunables.sectionTone.value
  var headerWeight = DrawerTunables.headerWeight.value
  var headerCase = DrawerTunables.headerCase.value
  var headerTracking = DrawerTunables.headerTracking.value
  var shortcutsTop = DrawerTunables.shortcutsTop.value
  var shortcutsGap = DrawerTunables.shortcutsGap.value
  var shortcutsBelow = DrawerTunables.shortcutsBelow.value
}

/// What the list shows besides its rows.
struct DrawerListShortcuts: Equatable {
  var catchUpCount = 0
  /// Catch Up just finished with nothing left: the row reads All Caught Up.
  /// The finish's identity (`CatchUpFeature.State.finishes`), played once.
  var catchUpFinish: Int?
  var canMarkAllRead = false
  /// The row is For You, not Catch Up.
  var isForYou = false
  var showsWhatsNew = false
  var catchUpMounted = false
  var whatsNewMounted = false

  var catchUpFinished: Bool { catchUpFinish != nil }
  var showsCatchUp: Bool { catchUpCount > 0 || catchUpFinished }
}

struct DrawerListModel: Equatable {
  var sections: [DrawerListSection: [DrawerListItem]] = [:]
  var rows: [String: DrawerListRow] = [:]
  var headerFollows: [DrawerSectionHeaderKind: Bool] = [:]
  var shortcuts = DrawerListShortcuts()
  /// A failed Delete or Archive, above the sections.
  var deletionError: String?
  var serverNote: ServerSwitchNote?
  var search = ""
  var footer: DrawerListFooter?
  /// Page answers read: each one checks the footer again.
  var pagesRead = 0
  var serverID = ""
  var reducedMotion = false
  var style = DrawerListStyle()

  nonisolated static let order: [DrawerListSection] = [.top, .pinned, .recents]
  static let ghostCount = 5
  /// Grey rows for a first read, which may be over before anyone sees them.
  var ghostsWait = false

  var transitionStructure: DrawerListStructure {
    DrawerListStructure(sections: sections, serverID: serverID, search: search, footer: footer)
  }
}

/// What the list needs from `HomeView` beyond Home's state: its view-local
/// values (selection, environment, insets), compared before any work.
struct DrawerListInputs: Equatable {
  var selectedSessionID: String?
  var reducedMotion: Bool
  var increasedContrast: Bool
  var isDrawerVisible: Bool
  /// Hides the system's bottom soft edge (`DrawerFooterBackdrop` draws one).
  var customBottom: Bool
  var hardBottomEdge: Bool
  /// Room under the title and above New Chat and Settings, beyond the
  /// safe area the header and controls take.
  var topGap: CGFloat
  var bottomGap: CGFloat
  /// How far the footer's glass controls rise above `.safeAreaBar`
  /// (`drawerControlsReach`). Added to `safeArea.bottom` so the list turns
  /// away touches across the buttons' entire height, not just their lower half.
  var footerReach: CGFloat = 0
  var style: DrawerListStyle
  /// Bumped as Catch Up hands back to the drawer: VoiceOver lands on its row.
  var catchUpFocusRequests = 0
  /// Server Flow: the server the drawer shows, which may still be connecting.
  var serverSwap: ServerSwapTarget?
  /// The names of each saved server's models, remembered on this phone, by its persistence ID.
  var modelNamesByServer: [String: ModelDisplayNames] = [:]
  /// Session List Options: how the list groups the chats, and the other computers it lists.
  var sessionList: DrawerSessionListOptions? = nil
  /// The side the drawer shows when the computer has both; nil leaves the list as it always was.
  var chatSide: ChatSide? = nil
}

/// Session List Options: the drawer's grouping and the other saved computers it lists.
struct DrawerSessionListOptions: Equatable {
  var showsOpen: Bool
  var grouping: SessionListGrouping
  /// The other saved computers the list shows, with the chats last read from each.
  var otherServers: [DrawerOtherServer] = []
}

struct DrawerOtherServer: Equatable {
  var server: OpenCodeServer
  var snapshot: OpenCodeHomeSnapshot
}

/// The other computers whose chats the drawer lists: saved (paired) servers only,
/// skipping the one in use and the ones the person hid, each with its last
/// snapshot read. A computer no longer paired keeps no place here, so its
/// cached chats are never listed or targeted.
func drawerOtherServers(
  savedServers: [OpenCodeServer],
  hiddenServerIDs: Set<String>,
  cachedSnapshots: [String: CachedHomeSnapshot],
  currentServerID: String
) -> [DrawerOtherServer] {
  var listed: [DrawerOtherServer] = []
  for server in savedServers {
    let id = server.persistenceID
    if id == currentServerID || hiddenServerIDs.contains(id) { continue }
    guard let cached = cachedSnapshots[id] else { continue }
    listed.append(DrawerOtherServer(server: server, snapshot: cached.snapshot))
  }
  return listed
}

/// What the list does that only `HomeView` can: its navigation and menus.
struct DrawerListActions {
  var select: (String) -> Void
  var menu: (OpenCodeSession, Bool) -> UIMenu
  var openCatchUp: () -> Void
  var openWhatsNew: () -> Void
  /// A tap in the footer band that `DrawerListCollectionView` turned away and
  /// that reached the list's container view instead of the SwiftUI buttons:
  /// `x` from the leading edge (flipped in RTL), `y` up from the list's bottom.
  var footerTapped: (CGPoint) -> Void = { _ in }
  /// Session List Options: a chat of another saved computer, which opens by switching to it.
  var selectOnServer: (OpenCodeServer, String) -> Void = { _, _ in }
  /// Session List Options: Close on an Open row.
  var closeSession: (OpenCodeServer, String) -> Void = { _, _ in }
}

/// Which footer control sits at a drawer-relative point (`x` from the leading
/// edge, `y` up from the drawer's bottom edge). Used when a tap in the footer
/// band reaches `DrawerListController.view` rather than the SwiftUI buttons.
enum DrawerFooterHitTarget: Equatable {
  case newSession
  case call
  case settings

  static func target(
    at point: CGPoint,
    drawerWidth: CGFloat,
    rowEdge: CGFloat,
    rowBottom: CGFloat,
    controlsHeight: CGFloat,
    newSessionWidth: CGFloat,
    trailingSlotWidth: CGFloat,
    showsCall: Bool
  ) -> DrawerFooterHitTarget? {
    guard point.y >= rowBottom, point.y <= rowBottom + controlsHeight else { return nil }
    if newSessionWidth > 0, point.x >= rowEdge, point.x <= rowEdge + newSessionWidth {
      return .newSession
    }
    let settingsMaxX = drawerWidth - rowEdge
    let settingsMinX = settingsMaxX - trailingSlotWidth
    if point.x >= settingsMinX, point.x <= settingsMaxX {
      return .settings
    }
    if showsCall {
      let callMinX = settingsMinX - trailingSlotWidth
      if point.x >= callMinX, point.x < settingsMinX {
        return .call
      }
    }
    return nil
  }
}

extension DrawerListModel {
  /// Home's state as the drawer shows it: shortcuts, then Pinned and Recents
  /// with their headers.
  @MainActor
  static func build(
    state: HomeFeature.State,
    inputs: DrawerListInputs,
    liftedID: String?,
    catchUpMounted: Bool,
    whatsNewMounted: Bool
  ) -> DrawerListModel {
    var model = DrawerListModel()
    let style = inputs.style
    model.style = style
    model.reducedMotion = inputs.reducedMotion
    model.search = state.search
    model.serverID = state.server.persistenceID
    model.deletionError = state.deletionError ?? state.inboxSidebarStatus.archiveError
    if let swap = inputs.serverSwap {
      model.serverID = swap.id
      if swap.isConnecting {
        // Ghost rows hold the other server's place until it answers.
        model.headerFollows[.recents] = false
        model.sections = [.top: [], .pinned: [], .recents: [.header(.recents)] + (0..<ghostCount).map(DrawerListItem.ghost)]
        return model
      }
      model.serverNote = state.serverSwitchNote
    }
    let status = state.statusSnapshot()
    let archiving = state.inboxSidebarStatus.archivedIDs
    let catchUpSessions = state.sessions.filter { !archiving.contains($0.id) && status.needsCatchUp($0) }
    let catchUpCount = catchUpSessions.count
    let showsWhatsNew = state.whatsNew.showsButton
    var shortcuts = DrawerListShortcuts()
    shortcuts.catchUpCount = catchUpCount
    if state.catchUpState.justFinished, catchUpCount == 0 {
      shortcuts.catchUpFinish = state.catchUpState.finishes
    }
    // For You leaves unread sessions out; its menu still reads them all.
    shortcuts.canMarkAllRead = (state.offersForYou ? state.sessions : catchUpSessions)
      .contains { status.indicator(for: $0) == .unread }
    shortcuts.isForYou = state.offersForYou
    shortcuts.showsWhatsNew = showsWhatsNew
    if state.search.isEmpty {
      shortcuts.catchUpMounted = catchUpMounted
      shortcuts.whatsNewMounted = whatsNewMounted
    }
    model.shortcuts = shortcuts
    let showsShortcuts = shortcuts.catchUpMounted || shortcuts.whatsNewMounted

    var top: [DrawerListItem] = []
    if model.serverNote != nil, state.search.isEmpty { top.append(.serverNote) }
    if shortcuts.catchUpMounted { top.append(.catchUp) }
    if shortcuts.whatsNewMounted { top.append(.whatsNew) }
    if model.deletionError != nil { top.append(.deletionError) }

    // Once per build, not per row: the sessions, the projects by ID and
    // folder, and today.
    let (pinned, recents) = state.drawerSessions
    let projects = OpenCodeProject.Lookup(state.projects)
    let day = DrawerTimestamp.Day(now: .now)
    let hiddenIDs = state.hiddenSessionIDs
    // Many chats, few models: each name is made once per build, each computer's own.
    var shortNames: [String: String] = [:]
    func modelName(_ session: OpenCodeSession, serverID: String) -> String? {
      guard var ref = session.model else { return nil }
      ref.variant = nil
      let key = serverID + "|" + ref.providerID + "|" + ref.id
      if let known = shortNames[key] { return known }
      let name = (inputs.modelNamesByServer[serverID] ?? ModelDisplayNames()).shortName(for: ref)
      shortNames[key] = name
      return name
    }
    func row(_ session: OpenCodeSession, pinned: Bool) -> DrawerListRow {
      // Every row has a project: a session in the home folder or at the
      // server's root gets one derived from its directory, so its tile is
      // stable from the first frame.
      let project = projects.resolved(for: session)
      let indicator = status.indicator(for: session)
      return DrawerListRow(
        session: session,
        isPinnedSection: pinned,
        selected: inputs.selectedSessionID == session.id,
        indicator: indicator,
        state: state.agentState(for: session, indicator: indicator, status: status),
        model: modelName(session, serverID: state.server.persistenceID),
        sign: state.pushedSigns[session.id],
        muted: status.isMuted(session.id),
        hidden: !hiddenIDs.isEmpty && hiddenIDs.contains(session.id),
        onlyChats: state.onlyChats,
        unread: status.isUnread(session),
        isLifted: liftedID == session.id,
        time: day.text(for: session.updatedAt),
        project: project,
        server: state.server,
        reducedMotion: inputs.reducedMotion,
        increasedContrast: inputs.increasedContrast,
        style: style
      )
    }

    func header(_ kind: DrawerSectionHeaderKind, follows: Bool) -> [DrawerListItem] {
      model.headerFollows[kind] = follows
      return style.sectionBreak == .header || follows ? [.header(kind)] : []
    }

    // Session List Options: the other computers' chats, from their last read snapshot.
    let options = state.search.isEmpty ? inputs.sessionList : nil
    let others = options?.otherServers ?? []
    var remoteRows: [String: DrawerListRow] = [:]
    if !others.isEmpty {
      var seen = Set(state.sessions.map(\.id))
      for other in others {
        let prefix = other.server.persistenceID + "|"
        let otherProjects = OpenCodeProject.Lookup(other.snapshot.projects)
        for session in other.snapshot.sessions {
          guard session.parentID == nil, !session.isArchived else { continue }
          guard !state.hiddenSessionKeys.contains(prefix + session.id) else { continue }
          // This phone's own chats stand in Chat; every other computer's by its agent.
          let remoteSide: ChatSide = other.server.isThisPhone ? .chat : ChatSideModel.side(of: session.agent)
          if let chatSide = inputs.chatSide, remoteSide != chatSide { continue }
          guard seen.insert(session.id).inserted else { continue }
          let running = other.snapshot.activeSessionIDs.contains(session.id)
          remoteRows[prefix + session.id] = DrawerListRow(
            session: session,
            isPinnedSection: false,
            selected: false,
            indicator: running ? .running : .none,
            state: AgentState(waitsForYou: false, isRunning: running, reported: session.reported, pushed: nil, speaks: false),
            model: modelName(session, serverID: other.server.persistenceID),
            muted: false,
            hidden: false,
            unread: false,
            isLifted: false,
            time: day.text(for: session.updatedAt),
            project: otherProjects.resolved(for: session),
            server: other.server,
            reducedMotion: inputs.reducedMotion,
            increasedContrast: inputs.increasedContrast,
            style: style,
            remote: true
          )
        }
      }
    }
    var names: [String: String] = [:]
    func serverName(_ server: OpenCodeServer) -> String? {
      guard !others.isEmpty else { return nil }
      if let known = names[server.persistenceID] { return known }
      let name = server.friendlyName
      names[server.persistenceID] = name
      return name
    }

    var pinnedItems: [DrawerListItem] = []
    var pinnedRows: [DrawerListRow] = []
    for session in pinned { pinnedRows.append(row(session, pinned: true)) }
    for key in state.pinnedSessionKeys {
      guard var remote = remoteRows[key] else { continue }
      remote.isPinnedSection = true
      pinnedRows.append(remote)
    }
    if !pinnedRows.isEmpty {
      pinnedItems = header(.pinned, follows: showsShortcuts)
      for listed in pinnedRows {
        model.rows[listed.session.id] = listed
        pinnedItems.append(.session(listed.session.id))
      }
    }

    var openItems: [DrawerListItem] = []
    if let options, options.showsOpen {
      let prefix = state.server.persistenceID + "|"
      let recentsByID = Dictionary(recents.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
      for key in state.openSessionKeys {
        let found: DrawerListRow?
        if key.hasPrefix(prefix) {
          found = recentsByID[String(key.dropFirst(prefix.count))].map { row($0, pinned: false) }
        } else {
          found = remoteRows[key]
        }
        guard var listed = found, model.rows[listed.session.id] == nil else { continue }
        if openItems.isEmpty { openItems = header(.open, follows: true) }
        listed.closable = true
        model.rows[listed.session.id] = listed
        openItems.append(.session(listed.session.id))
      }
    }

    var recentItems: [DrawerListItem] = []
    if let options {
      let labelled = options.grouping != .project && options.grouping != .server
      var history: [DrawerListRow] = []
      for session in recents where model.rows[session.id] == nil {
        var listed = row(session, pinned: false)
        if labelled { listed.serverName = serverName(state.server) }
        history.append(listed)
      }
      for remote in remoteRows.values where model.rows[remote.session.id] == nil {
        var listed = remote
        if labelled { listed.serverName = serverName(remote.server) }
        history.append(listed)
      }
      if !remoteRows.isEmpty {
        // Newest first; the id settles a tie, so a rebuild never swaps two rows.
        history.sort { a, b in
          if a.session.updatedAt != b.session.updatedAt { return a.session.updatedAt > b.session.updatedAt }
          return a.session.id < b.session.id
        }
      }
      switch options.grouping {
      case .server where !others.isEmpty:
        var computers: [String: OpenCodeServer] = [:]
        var groups: [String: [DrawerListRow]] = [:]
        var order: [String] = []
        for listed in history {
          let id = listed.server.persistenceID
          if groups[id] == nil {
            order.append(id)
            computers[id] = listed.server
          }
          groups[id, default: []].append(listed)
        }
        let currentID = state.server.persistenceID
        let sorted = order.sorted { a, b in
          if a == b { return false }
          if a == currentID { return true }
          if b == currentID { return false }
          let aNewest = groups[a]?.first?.session.updatedAt ?? .distantPast
          let bNewest = groups[b]?.first?.session.updatedAt ?? .distantPast
          if aNewest != bNewest { return aNewest > bNewest }
          return a < b
        }
        for id in sorted {
          guard let computer = computers[id], let rows = groups[id], !rows.isEmpty else { continue }
          recentItems.append(.computerHeader(serverID: id, name: computer.friendlyName))
          for listed in rows {
            model.rows[listed.session.id] = listed
            recentItems.append(.session(listed.session.id))
          }
        }
      case .date:
        let calendar = Calendar.autoupdatingCurrent
        let today = calendar.startOfDay(for: .now)
        var shown: DrawerSectionHeaderKind?
        for listed in history {
          let start = calendar.startOfDay(for: listed.session.updatedAt)
          let kind: DrawerSectionHeaderKind
          if start >= today {
            kind = .today
          } else if start >= (calendar.date(byAdding: .day, value: -1, to: today) ?? today) {
            kind = .yesterday
          } else {
            kind = .older
          }
          if kind != shown {
            recentItems += header(kind, follows: true)
            shown = kind
          }
          model.rows[listed.session.id] = listed
          recentItems.append(.session(listed.session.id))
        }
      case .project:
        var projects: [String: String] = [:]
        var groups: [String: [DrawerListRow]] = [:]
        var order: [String] = []
        for listed in history {
          guard let project = listed.project, let groupID = listed.groupID else { continue }
          if groups[groupID] == nil {
            order.append(groupID)
            projects[groupID] = project.name
          }
          groups[groupID, default: []].append(listed)
        }
        let sorted = order.sorted { a, b in
          let aNewest = groups[a]?.first?.session.updatedAt ?? .distantPast
          let bNewest = groups[b]?.first?.session.updatedAt ?? .distantPast
          if aNewest != bNewest { return aNewest > bNewest }
          return a < b
        }
        for id in sorted {
          guard let name = projects[id], let rows = groups[id], !rows.isEmpty else { continue }
          recentItems.append(.projectHeader(projectID: id, name: name))
          for listed in rows {
            model.rows[listed.session.id] = listed
            recentItems.append(.session(listed.session.id))
          }
        }
      default:
        if !history.isEmpty { recentItems += header(.recents, follows: true) }
        for listed in history {
          model.rows[listed.session.id] = listed
          recentItems.append(.session(listed.session.id))
        }
      }
    } else if !recents.isEmpty {
      recentItems = header(.recents, follows: !pinned.isEmpty || showsShortcuts)
      for session in recents where model.rows[session.id] == nil {
        model.rows[session.id] = row(session, pinned: false)
        recentItems.append(.session(session.id))
      }
    } else if pinned.isEmpty, openItems.isEmpty, !state.search.isEmpty || state.hasConnected || state.snapshotLoaded, state.drawerListFooter == nil {
      recentItems = [.empty]
    } else if pinned.isEmpty, openItems.isEmpty, state.search.isEmpty, state.drawerListFooter == nil, state.connection.displayedStatus == .connected {
      // Nothing of this server was ever read, and nothing says yet that it is out of reach.
      model.ghostsWait = true
      recentItems = (0..<ghostCount).map(DrawerListItem.ghost)
    }
    if let footer = state.drawerListFooter {
      model.footer = footer
      model.pagesRead = state.sessionPages.pagesRead
      recentItems.append(.footer)
    } else if state.search.isEmpty, state.hasConnected || state.snapshotLoaded, state.hasArchivedSessions {
      recentItems.append(.archived)
    }
    model.sections = [.top: top, .pinned: pinnedItems, .recents: openItems + recentItems]
    return model
  }

  /// The inputs `DrawerShortcutMotion.sync` takes, derived from the built model.
  func shortcutInputs(isSettingsShown: Bool, isDrawerVisible: Bool) -> DrawerShortcutInputs {
    DrawerShortcutInputs(
      showsCatchUp: shortcuts.showsCatchUp,
      catchUpCount: shortcuts.catchUpCount,
      catchUpFinish: shortcuts.catchUpFinish,
      canMarkAllRead: shortcuts.canMarkAllRead,
      showsWhatsNew: shortcuts.showsWhatsNew,
      searchIsEmpty: search.isEmpty,
      serverID: serverID,
      isSettingsShown: isSettingsShown,
      isDrawerVisible: isDrawerVisible,
      reducedMotion: reducedMotion
    )
  }
}
