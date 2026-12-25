import ComposableArchitecture
import SwiftUI

/// Chat (`chat`), Look around and You, with their bar. The chat stays under
/// the other two, so nothing in it restarts. While somebody types, or Settings
/// is open, the bar gives its place up.
struct StartTabs<Chat: View>: View {
  let store: StoreOf<AppFeature>
  let hasComputer: Bool
  @ViewBuilder let chat: Chat
  @Shared(.savedServers) private var savedServers
  @State private var isTyping = false

  var body: some View {
    let showsSettings = store.home?.isSettingsShown == true
    let start = store.scope(state: \.start, action: \.start)
    let tab = showsSettings ? .chat : start.tab
    VStack(spacing: 0) {
      ZStack {
        chat
          .accessibilityHidden(tab != .chat)
        switch tab {
        case .chat: EmptyView()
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
      }
      if !showsSettings, !isTyping { StartTabBar(tab: tab) { start.send(.tabPicked($0)) } }
    }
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
