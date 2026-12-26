import ComposableArchitecture
import SwiftUI

/// With a computer: Home, Chat, Rho, Code and Everything, with the bar; the chat itself
/// (`chat`) stays under them, so nothing in it restarts, and has no bar on a phone. Without
/// one: the sample chat, Look around and You. While somebody types, or Settings is open,
/// the bar gives its place up.
struct StartTabs<Chat: View>: View {
  let store: StoreOf<AppFeature>
  let hasComputer: Bool
  @ViewBuilder let chat: Chat
  @Shared(.savedServers) private var savedServers
  @Shared(.barBack) private var barBack
  @Shared(.terminalsDoor) private var door
  @Environment(\.horizontalSizeClass) private var width
  @State private var isTyping = false

  var body: some View {
    let showsSettings = store.home?.isSettingsShown == true
    let start = store.scope(state: \.start, action: \.start)
    let usesBar = hasComputer && start.usesBar
    let tab: StartFeature.Tab = showsSettings || start.showsChat ? .thread : start.tab
    let isFolderOpen = usesBar && start.isFolderOpen && !showsSettings
    let home: StoreOf<HomeFeature>? = store.scope(\.home, action: \.home)
    // A wide screen keeps the bar under the chat too: its header has the sidebar's button, not Back.
    let showsBar = !showsSettings && !isTyping && (!usesBar || isFolderOpen || tab != .thread || width == .regular)
    VStack(spacing: 0) {
      ZStack {
        chat
          .accessibilityHidden(tab != .thread || isFolderOpen)
        switch tab {
        case .thread: EmptyView()
        case .home:
          if let home { BarHomeView(home: home, start: start) }
        case .chat:
          if let home, usesBar { BarChatView(home: home, start: start) }
        case .rho:
          if let home { BarRhoView(home: home, start: start) }
        case .code:
          if let home { BarCodeView(home: home, start: start) }
        case .look: LookAroundView(store: start, catalog: .bundled, hasComputer: hasComputer)
        case .you:
          YouView(
            store: start, catalog: .bundled, person: person, computers: savedServers.count { !$0.isThisPhone },
            plan: store.scope(state: \.account.plan, action: \.account.plan)
          )
          .task(id: store.account.account) {
            store.send(.account(.creditRequested))
            store.send(.account(.plan(.requested)))
          }
        }
        if isFolderOpen, let home {
          BarFolderView(start: start, server: home.state.server, onlyChats: home.state.onlyChats)
        }
      }
      if showsBar {
        if usesBar {
          AppBar(tab: tab, isFolderOpen: isFolderOpen, pins: start.pins.compactMap(FolderCard.card)) { action in
            // A pinned card leads where it leads from the folder.
            if case let .cardOpened(id) = action {
              BarDoors.open(id, start: start, door: $door)
            } else {
              start.send(action)
            }
          }
        } else {
          StartTabBar(tab: tab == .thread ? .chat : tab) { start.send(.tabPicked($0)) }
        }
      }
    }
    .background(ThemePalette.canvas)
    .onChange(of: usesBar && tab == .thread && !showsSettings && width != .regular, initial: true) { _, isShown in
      $barBack.withLock { $0.isShown = isShown }
    }
    .onChange(of: barBack.taps) { _, _ in start.send(.backTapped) }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in isTyping = true }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isTyping = false }
  }

  private var person: StartPerson? {
    guard let account = store.account.account else { return nil }
    let ways = ["apple": "Apple", "google": "Google", "github": "GitHub"]
    return StartPerson(
      name: account.email ?? "RHOBEAR", signedInWith: account.signedInWith.flatMap { ways[$0] },
      isLeaving: store.account.isSigningOut || store.account.isDeleting, credit: store.account.credit?.text
    )
  }
}

/// Chat, Look around, You: the app's three places, at the bottom.
private struct StartTabBar: View {
  let tab: StartFeature.Tab
  let onPick: (StartFeature.Tab) -> Void

  var body: some View {
    HStack(spacing: 0) {
      place(.chat, "square.and.pencil", "Chat")
      place(.look, "magnifyingglass", "Look around")
      place(.you, "gearshape", "You")
    }
    .frame(maxWidth: 560)
    .frame(maxWidth: .infinity)
    .background(ThemePalette.canvas, ignoresSafeAreaEdges: .bottom)
    .overlay(alignment: .top) {
      ThemePalette.border
        .frame(height: 0.5)
    }
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isTabBar)
  }

  private func place(_ place: StartFeature.Tab, _ symbol: String, _ name: String) -> some View {
    let isHere = place == tab
    return Button { onPick(place) } label: {
      VStack(spacing: 2) {
        Image(systemName: symbol)
          .font(.system(size: 20))
          .frame(height: 24)
          .accessibilityHidden(true)
        Text(name)
          .font(.caption2.weight(isHere ? .semibold : .regular))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .dynamicTypeSize(...DynamicTypeSize.accessibility1)
      .foregroundStyle(isHere ? ThemePalette.accent : ThemePalette.secondaryText)
      .frame(maxWidth: .infinity, minHeight: 50)
      .openCodeTapTarget()
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isHere ? .isSelected : [])
  }
}

/// Over the onboarding's opening: the first start's pages, or the tabs of somebody who only looks around.
struct StartOverlay: View {
  let store: StoreOf<AppFeature>
  @State private var showsModels = false

  var body: some View {
    if store.looksAround {
      StartTabs(store: store, hasComputer: false) {
        SampleChatView(catalog: .bundled, onPhoneModels: { showsModels = true }) { store.send(.start(.go(.connect))) }
      }
      .sheet(isPresented: $showsModels) {
        NavigationStack {
          PhoneModelsView {
            showsModels = false
            store.send(.serverTapped(.thisPhone))
          }
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Close") { showsModels = false }
            }
          }
        }
      }
    } else if store.showsStart {
      let account = store.scope(state: \.account, action: \.account)
      StartView(store: store.scope(state: \.start, action: \.start), catalog: .bundled, isSignedIn: account.account != nil) {
        SignInOptions(store: account)
      } computers: {
        AccountComputers(store: account)
      }
    }
  }
}
