import ComposableArchitecture
import SwiftUI

/// "How Freely May It Work?" in the session's menu.
nonisolated enum GuardChoiceAction: Equatable, Sendable {
  case shown
  case loaded(sessionID: String, GuardState?)
  case picked(GuardMode)
  case failed(sessionID: String, before: GuardState?)
}

extension GuardMode {
  var title: String {
    switch self {
    case .ask: "Ask Me First"
    case .big: "Ask Before Big Changes"
    case .go: "Full Access"
    }
  }

  var symbol: String {
    switch self {
    case .ask: "hand.raised"
    case .big: "exclamationmark.shield"
    case .go: "hare"
    }
  }
}

extension SessionFeature {
  func guardChoice(_ action: GuardChoiceAction, in state: inout State) -> Effect<Action> {
    guard let session = state.session else {
      state.guardState = nil
      return .none
    }
    let server = state.server
    switch action {
    case .shown:
      if state.guardSessionID != session.id {
        state.guardSessionID = session.id
        state.guardState = nil
      }
      return .run { send in
        // A computer that can't answer now leaves the last word standing.
        guard let guardState = try? await openCodeClient.guardState(server, session.id) else { return }
        await send(.guardChoice(.loaded(sessionID: session.id, guardState)))
      }

    case let .loaded(sessionID, guardState):
      guard sessionID == session.id else { return .none }
      state.guardState = guardState
      return .none

    case let .picked(mode):
      // "Just go" is switched on at the computer only.
      guard mode != .go, let before = state.guardState, before.now.mode != mode else { return .none }
      state.guardState = GuardState(now: .init(mode: mode), from: "chat")
      haptics.play(.selection)
      return .run { send in
        do throws(OpenCodeClientError) {
          try await openCodeClient.setGuardMode(server, session.id, mode)
        } catch {
          await send(.guardChoice(.failed(sessionID: session.id, before: before)))
        }
      }

    case let .failed(sessionID, before):
      guard sessionID == session.id else { return .none }
      state.guardState = before
      haptics.play(.error)
      return .none
    }
  }
}

nonisolated extension GuardMode {
  /// A computer that lets in only single chats takes nothing wider from the
  /// phone, only the way back to asking.
  static func choices(from now: Self, onlyChats: Bool) -> [Self] {
    guard onlyChats else { return allCases }
    return now == .ask ? [] : allCases.filter { $0 == .ask || $0 == now }
  }
}

struct GuardChoiceMenu: View {
  let guardState: GuardState
  let modes: [GuardMode]
  let onPick: (GuardMode) -> Void

  var body: some View {
    let current = guardState.now.mode
    Menu {
      ForEach(modes, id: \.self) { mode in
        Toggle(isOn: Binding(get: { current == mode }, set: { _ in onPick(mode) })) {
          Text(mode.title)
          Text(detail(mode))
        }
        .disabled(mode == .go && current != .go)
        .accessibilityIdentifier("session-menu-guard-\(mode.rawValue)")
      }
    } label: {
      Label("How Freely May It Work?", systemImage: current.symbol)
      Text(current.title)
    }
    .accessibilityIdentifier("session-menu-guard")
  }

  private func detail(_ mode: GuardMode) -> String {
    switch mode {
    case .ask: "Before every change. Reading is free."
    case .big: "Before it deletes a lot, sends, publishes, pays or goes into another computer."
    case .go where guardState.now.mode == .go:
      guardState.ends.map { "On until \($0.formatted(date: .omitted, time: .shortened)). Pick another to end it." }
        ?? "On. Pick another to end it."
    case .go: "Never asks. Switch it on at your computer."
    }
  }
}

/// Stands in the chat's header for as long as nothing is asked; a tap ends it.
struct JustGoSign: View {
  let ends: Date?
  let onEnd: () -> Void

  var body: some View {
    Button(action: onEnd) {
      HStack(spacing: 6) {
        Text("Full Access")
        Image(systemName: "xmark")
          .imageScale(.small)
      }
      .font(.footnote.weight(.semibold))
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .foregroundStyle(ThemePalette.waiting)
      .lineLimit(1)
      .fixedSize()
      .padding(.horizontal, 12)
      .frame(height: 44)
      .openCodeGlass(in: .capsule, interactive: true)
      .contentShape(.capsule)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Full Access is on. Nothing is asked.")
    .accessibilityHint("Ends it: big changes are asked again")
    .accessibilityValue(ends.map { "Until \($0.formatted(date: .omitted, time: .shortened))" } ?? "")
    .accessibilityIdentifier("session-just-go")
  }
}
