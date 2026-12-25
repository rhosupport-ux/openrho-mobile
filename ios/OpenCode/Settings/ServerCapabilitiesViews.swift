import ComposableArchitecture
import SwiftUI

/// The "Paste the Code" alert a `code`-mode sign-in needs, for every page
/// that can sign in.
struct CapabilitiesCodeAlert: ViewModifier {
  let store: StoreOf<ServerCapabilitiesFeature>
  @State private var code = ""

  func body(content: Content) -> some View {
    content
      .alert(
        "Paste the Code",
        isPresented: Binding(
          get: { store.awaitingCode },
          set: { if !$0, store.awaitingCode { store.send(.codeCancelled) } }
        )
      ) {
        TextField("Code", text: $code)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button("Cancel", role: .cancel) {
          code = ""
          store.send(.codeCancelled)
        }
        Button("Sign In") {
          store.send(.codeSubmitted(code))
          code = ""
        }
      } message: {
        Text(store.signIn?.attempt.instructions ?? "")
      }
      .hidesFromScreenshots(while: store.awaitingCode)
  }
}

extension View {
  func capabilitiesCodeAlert(_ store: StoreOf<ServerCapabilitiesFeature>) -> some View {
    modifier(CapabilitiesCodeAlert(store: store))
  }

  /// The key door, over any page that found this phone isn't let in yet.
  func capabilitiesDoor(_ store: StoreOf<ServerCapabilitiesFeature>) -> some View {
    fullScreenCover(item: Binding(
      get: { store.scope(state: \.door, action: \.door.presented) },
      set: { if $0 == nil { store.send(.door(.dismiss)) } }
    )) { door in
      KeyDoorView(store: door)
    }
  }

  /// Reads the list again when the app comes back.
  func capabilitiesReturnRefresh(_ store: StoreOf<ServerCapabilitiesFeature>) -> some View {
    modifier(CapabilitiesReturnRefresh(store: store))
  }
}

private struct CapabilitiesReturnRefresh: ViewModifier {
  let store: StoreOf<ServerCapabilitiesFeature>
  @Environment(\.scenePhase) private var scenePhase

  func body(content: Content) -> some View {
    content.onChange(of: scenePhase) { _, phase in
      if phase == .active { store.send(.refreshPulled) }
    }
  }
}
