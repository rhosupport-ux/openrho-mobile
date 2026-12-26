import ComposableArchitecture
import SwiftUI

nonisolated enum ProjectPickerTunables {
  static let rowInset = Tunable<CGFloat>("projectPicker.rows.inset", "Row inset", default: 16, in: 12...24, step: 1)
  static let rowPadding = Tunable<CGFloat>("projectPicker.rows.padding", "Row vertical padding", default: 10, in: 6...16, step: 1)
  static let pathGap = Tunable<CGFloat>("projectPicker.rows.pathGap", "Name to path", default: 4, in: 2...8, step: 1)
  static let accessoryWidth = Tunable<CGFloat>("projectPicker.rows.accessoryWidth", "Accessory column", default: 20, in: 16...28, step: 1)
  static let sectionGap = Tunable<CGFloat>("projectPicker.rows.sectionGap", "Section gap", default: 12, in: 8...24, step: 1)
  static let searchGap = Tunable<CGFloat>("projectPicker.rows.searchGap", "Search to rows", default: 8, in: 0...20, step: 1)
}

/// Screen-local slots, not recency: a refresh or another pick must not move
/// a folder out from under the finger. An unlisted choice uses the last slot.
/// A new draft visit or server starts again from its current recency order.
struct DraftProjectOrder {
  private(set) var projects: [OpenCodeProject] = []
  private var identity: SessionFeature.State.TaskIdentity?

  mutating func update(_ candidates: [OpenCodeProject], chosen: OpenCodeProject?, identity: SessionFeature.State.TaskIdentity) {
    if self.identity != identity {
      self.identity = identity
      projects = []
    }
    if projects.isEmpty {
      var directories: Set<String> = []
      projects = Array(candidates.filter { directories.insert($0.directory).inserted }.prefix(SessionFeature.State.recentProjectLimit))
    } else {
      // Refresh names/IDs without changing the folders' screen positions.
      projects = projects.map { project in candidates.first { $0.directory == project.directory } ?? project }
      for project in candidates where projects.count < SessionFeature.State.recentProjectLimit {
        if !projects.contains(where: { $0.directory == project.directory }) { projects.append(project) }
      }
    }
    guard let chosen, !projects.contains(where: { $0.directory == chosen.directory }) else { return }
    if projects.count == SessionFeature.State.recentProjectLimit { projects.removeLast() }
    projects.append(chosen)
  }
}

/// The stable stack owns the transaction; the replaced text cannot own it
/// because its identity is removed on the very frame that needs animating.
struct ProjectHeaderSubtitle: View {
  var project: String
  @Environment(\.accessibilityReduceMotion) private var reducedMotion

  var body: some View {
    ZStack {
      Text(project)
        .id(project)
        .transition(.titleRoll(reduceMotion: reducedMotion))
    }
    .animation(Motion.swap.animation(reduceMotion: reducedMotion), value: project)
  }
}

/// A draft's recent projects, listed above the composer (D-34), each with its
/// real path: the chosen one carries a filled folder, its name in semibold
/// primary, and a quiet highlight that slides between rows. All Projects opens
/// the Project sheet, which also browses the server's folders. Once the person
/// writes, the list leaves: the message box's own first line (`PlaceChip`)
/// says where the chat runs.
struct DraftProjectList: View {
  var identity: SessionFeature.State.TaskIdentity
  var server: OpenCodeServer
  var projects: [OpenCodeProject]
  /// The draft's project; a listed one at its folder counts as it.
  var chosen: OpenCodeProject?
  var onPick: (OpenCodeProject) -> Void
  var onAll: () -> Void
  /// The saved computers, the one in use first: with a second, the list leads with it.
  var computers: [OpenCodeServer] = []
  var onPickComputer: (OpenCodeServer) -> Void = { _ in }
  /// A Chat chat has no folder to pick: only the computer row shows.
  var showsFolders = true
  @Namespace private var highlight
  @State private var order = DraftProjectOrder()
  @Environment(\.accessibilityReduceMotion) private var reducedMotion
  /// The folders' column, so names line up at every text size.
  @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 22

  var body: some View {
    let projects = visibleProjects
    let chosenIndex = projects.firstIndex(where: isChosen)
    VStack(spacing: 0) {
    // The computer the chat starts on, above the folders: another one's folders
    // and models come with it.
    if computers.count > 1, let current = computers.first {
      Menu {
        ForEach(Array(computers.dropFirst()), id: \.persistenceID) { server in
          Button(server.friendlyName) { onPickComputer(server) }
        }
      } label: {
        HStack(spacing: 12) {
          Image(systemName: current.isThisPhone ? "iphone" : "desktopcomputer")
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(width: iconWidth)
            .accessibilityHidden(true)
          Text(current.friendlyName)
            .font(.body)
            .foregroundStyle(.primary)
            .lineLimit(1)
          Spacer(minLength: 0)
          Image(systemName: "chevron.down")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
        }
        .padding(.leading, 17)
        .padding(.trailing, 16)
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(current.friendlyName)
      .accessibilityHint("Chooses the computer")
      .accessibilityIdentifier("draft-computer-row")
    }
    if showsFolders {
    VStack(spacing: 0) {
      // Keep the layout slots alive while an old folder fades out: putting
      // the transition directly in the stack temporarily adds a sixth row.
      ForEach(Array(projects.enumerated()), id: \.offset) { index, project in
        let isChosen = index == chosenIndex
        ZStack {
          Button { onPick(project) } label: {
            row(title: project.name, path: project.directory, chosen: isChosen) {
              ProjectIconTile(project: project, server: server, side: 20, muted: !isChosen)
            }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(project.name)
          .accessibilityValue(project.directory)
          .accessibilityAddTraits(isChosen ? .isSelected : [])
          .accessibilityIdentifier("draft-project-row")
          .id(project.directory)
          .transition(.opacity)
        }
      }
      Button(action: onAll) {
        row(
          title: projects.isEmpty ? "Choose Folder…" : "All Projects",
          path: nil,
          chosen: false
        ) {
          Image(systemName: projects.isEmpty ? "folder.badge.plus" : "magnifyingglass")
            .font(.body)
            .foregroundStyle(.secondary)
        }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("draft-projects-all")
    }
    .animation(Motion.layout.animation(reduceMotion: reducedMotion), value: self.chosen)
    .onChange(of: identity, initial: true) { _, identity in order.update(self.projects, chosen: chosen, identity: identity) }
    .onChange(of: self.projects) { _, projects in order.update(projects, chosen: chosen, identity: identity) }
    .onChange(of: chosen) { _, chosen in order.update(self.projects, chosen: chosen, identity: identity) }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("draft-projects")
    }
    }
  }

  private var visibleProjects: [OpenCodeProject] {
    var next = order
    next.update(projects, chosen: chosen, identity: identity)
    return next.projects
  }

  private func isChosen(_ project: OpenCodeProject) -> Bool {
    guard let chosen else { return false }
    return project.id == chosen.id || project.directory == chosen.directory
  }

  private func row<Leading: View>(title: String, path: String?, chosen: Bool, @ViewBuilder leading: () -> Leading) -> some View {
    HStack(spacing: 12) {
      leading()
        .frame(width: iconWidth)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        Text(title)
          .font(chosen ? .body.weight(.semibold) : .body)
          .foregroundStyle(chosen ? .primary : .secondary)
          .lineLimit(1)
        if let path {
          Text(path)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      .padding(.vertical, 4)
      Spacer(minLength: 0)
    }
    // The folder lines up under the composer's +.
    .padding(.leading, 17)
    .padding(.trailing, 16)
    .frame(minHeight: 44)
    .background {
      if chosen {
        let fill = Capsule().fill(Color.primary.opacity(0.06))
        // Under Reduce Motion it cross-fades in place.
        if reducedMotion {
          fill
        } else {
          fill.matchedGeometryEffect(id: "chosen", in: highlight)
        }
      }
    }
    .openCodeTapTarget()
  }
}

/// The Project sheet: search, Choose Folder… (the server's folders), then
/// every project, the chosen one checked. One navigation stack throughout,
/// so nothing swaps under it while it slides away.
struct ProjectPickerSheet: View {
  @Bindable var store: StoreOf<SessionFeature>
  /// The saved computers, the one in use first, while there is more than one.
  var computers: [OpenCodeServer] = []

  /// A path typed or pasted into the search opens that folder: the computer
  /// lists it, or says it can't.
  private var typedPath: String? {
    let text = store.projectFilter.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.hasPrefix("/") || ServerPath.isWindows(text) ? text : nil
  }

  var body: some View {
    NavigationStack(path: routes) {
      projectList
        .navigationDestination(for: FolderBrowserFeature.Route.self) { route in
          if let browser = store.scope(state: \.folderBrowser, action: \.folderBrowser.presented) {
            // A climb replaces the folder in place: a fresh view loads it
            // and clears the search.
            FolderBrowserView(store: browser, route: route)
              .id(route)
          }
        }
    }
    .presentationDetents([.medium, .large])
  }

  private var routes: Binding<[FolderBrowserFeature.Route]> {
    Binding(
      get: { store.folderBrowser?.routes ?? [] },
      set: { if store.folderBrowser != nil { store.send(.folderBrowser(.presented(.routesChanged($0)))) } }
    )
  }

  private var projectList: some View {
    List {
      if let current = computers.first {
        Section {
          Menu {
            ForEach(Array(computers.dropFirst()), id: \.persistenceID) { server in
              Button(server.friendlyName) { store.send(.serverPicked(server)) }
            }
          } label: {
            Label(current.friendlyName, systemImage: current.isThisPhone ? "iphone" : "desktopcomputer")
          }
          .accessibilityHint("Chooses the computer")
          .accessibilityIdentifier("picker-computer")
        }
      }
      if store.folderBrowser != nil {
        Section {
          if let typedPath {
            NavigationLink(value: FolderBrowserFeature.Route(path: typedPath)) {
              Text("Open \(typedPath)")
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.tint)
                .frame(minHeight: 24)
            }
            .listRowInsets(rowInsets)
            .accessibilityIdentifier("typed-path")
          }
          NavigationLink(value: FolderBrowserFeature.Route(path: nil)) {
            HStack {
              Text("Choose Folder…")
              Spacer()
              Image(systemName: "folder.badge.plus")
                .frame(width: ProjectPickerTunables.accessoryWidth.value)
                .accessibilityHidden(true)
            }
            .foregroundStyle(.tint)
            .frame(minHeight: 24)
          }
          .listRowInsets(rowInsets)
          .accessibilityIdentifier("choose-folder")
        }
      }
      Section {
        ForEach(store.filteredProjects) { project in
          let chosen = store.draftProject.map { $0.id == project.id || $0.directory == project.directory } ?? false
          Button {
            store.send(.projectPicked(project))
          } label: {
            HStack(spacing: ProjectPickerTunables.rowInset.value) {
              ProjectIconTile(project: project, server: store.server, side: 24)
              VStack(alignment: .leading, spacing: ProjectPickerTunables.pathGap.value) {
                Text(project.name)
                  .font(.body)
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                Text(project.directory)
                  .font(.footnote)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
              Spacer()
              Image(systemName: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: ProjectPickerTunables.accessoryWidth.value)
                .opacity(chosen ? 1 : 0)
                .allowsHitTesting(false)
                // The row's selected trait says it.
                .accessibilityHidden(true)
            }
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .listRowInsets(rowInsets)
          .accessibilityLabel(project.name)
          .accessibilityValue(project.directory)
          .accessibilityAddTraits(chosen ? .isSelected : [])
        }
      }
    }
    .listStyle(.insetGrouped)
    .listSectionSpacing(ProjectPickerTunables.sectionGap.value)
    .contentMargins(.top, ProjectPickerTunables.searchGap.value, for: .scrollContent)
    .overlay {
      if !store.projectFilter.isEmpty, store.filteredProjects.isEmpty, typedPath == nil {
        ContentUnavailableView.search(text: store.projectFilter)
      }
    }
    .searchable(text: $store.projectFilter, placement: .alwaysVisibleDrawer(), prompt: "Search, or paste a path")
    .navigationTitle("Project")
    .screenName("Project Picker")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel") { store.activePicker = nil }
      }
    }
  }

  private var rowInsets: EdgeInsets {
    EdgeInsets(top: ProjectPickerTunables.rowPadding.value, leading: ProjectPickerTunables.rowInset.value,
               bottom: ProjectPickerTunables.rowPadding.value, trailing: ProjectPickerTunables.rowInset.value)
  }
}

/// One folder on the server: its path, the folders inside it, and Select.
/// The title menu climbs to any folder above it.
struct FolderBrowserView: View {
  let store: StoreOf<FolderBrowserFeature>
  let route: FolderBrowserFeature.Route
  @State private var filter = ""

  var body: some View {
    let directory = store.state.directory(route)
    List {
      Section {
        switch store.listings[route] {
        case let .loaded(listing)?:
          ForEach(visible(listing.folders), id: \.self) { folder in
            NavigationLink(value: FolderBrowserFeature.Route(path: folder)) {
              Label(FolderBrowserFeature.name(of: folder), systemImage: "folder")
            }
          }
        default:
          EmptyView()
        }
      } header: {
        if let directory {
          Text(directory)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.head)
            .textCase(nil)
            .accessibilityLabel("Path")
            .accessibilityValue(directory)
            .accessibilityIdentifier("folder-path")
        }
      }
    }
    .listStyle(.plain)
    .overlay { state }
    .navigationTitle(directory.map(FolderBrowserFeature.name(of:)) ?? "Folder")
    .screenName("Project Picker › Choose Folder")
    .navigationBarTitleDisplayMode(.inline)
    .toolbarTitleMenu {
      if let directory {
        ForEach(FolderBrowserFeature.ancestors(of: directory).reversed(), id: \.self) { ancestor in
          Button(FolderBrowserFeature.name(of: ancestor), systemImage: "folder") {
            store.send(.ancestorTapped(ancestor))
          }
        }
      }
    }
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Select") { store.send(.selectTapped(route)) }
          .disabled(!store.state.canSelect(route))
          .accessibilityLabel("Select Folder")
          .accessibilityValue(directory ?? "")
      }
    }
    .searchable(text: $filter, prompt: "Search")
    .task(id: route) { store.send(.folderAppeared(route)) }
  }

  private func visible(_ folders: [String]) -> [String] {
    guard !filter.isEmpty else { return folders }
    return folders.filter { FolderBrowserFeature.name(of: $0).localizedStandardContains(filter) }
  }

  @ViewBuilder private var state: some View {
    switch store.listings[route] {
    case nil, .loading?:
      LoadingPage()
    case let .failed(message)?:
      ContentUnavailableView {
        Label("Couldn’t Open Folder", systemImage: "exclamationmark.triangle")
      } description: {
        Text(message)
      } actions: {
        Button("Try Again") { store.send(.retryTapped(route)) }
      }
    case let .loaded(listing)?:
      if visible(listing.folders).isEmpty {
        if filter.isEmpty {
          ContentUnavailableView("No Folders", systemImage: "folder")
        } else {
          ContentUnavailableView.search(text: filter)
        }
      }
    }
  }
}

extension SearchFieldPlacement {
  /// `_UISearchPresentationController` aborts with `_screenBasedFocusUnsupported`
  /// when `.navigationBarDrawer(displayMode: .always)` lays out on Mac ("Designed for iPad").
  static func alwaysVisibleDrawer(isiOSAppOnMac: Bool = ProcessInfo.processInfo.isiOSAppOnMac) -> Self {
    isiOSAppOnMac ? .automatic : .navigationBarDrawer(displayMode: .always)
  }
}
