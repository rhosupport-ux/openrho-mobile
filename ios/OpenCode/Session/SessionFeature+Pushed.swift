import ComposableArchitecture
import SwiftUI

nonisolated enum PushedAction: Equatable, Sendable {
  /// The chat opened, or its agent stopped.
  case asked
  case loaded(sessionID: String, PushedWork?)
  case linkTapped(URL)
  case closed
}

extension SessionFeature.State {
  /// The card's work: never while the agent is at it, and not after the person put it away.
  var shownPushedWork: PushedWork? {
    guard !isBusy, let work = pushedWork, let newest = work.items.first, newest.sessionID == session?.id,
          closedPushed != newest else { return nil }
    return work
  }
}

extension SessionFeature {
  func pushed(_ action: PushedAction, in state: inout State) -> Effect<Action> {
    switch action {
    case .asked:
      guard let session = state.session, !state.isBusy else { return .none }
      if state.pushedWork?.items.first?.sessionID != session.id { state.pushedWork = nil }
      let server = state.server
      return .run { send in
        // A computer that can't answer now leaves the last word standing.
        guard let work = try? await openCodeClient.pushedWork(server, session.id) else { return }
        await send(.pushed(.loaded(sessionID: session.id, work)))
      }
      .cancellable(id: CancelID.pushed, cancelInFlight: true)

    case let .loaded(sessionID, work):
      guard sessionID == state.session?.id else { return .none }
      state.pushedWork = work
      return .none

    case let .linkTapped(url):
      let openURL = openURL
      return .run { _ in await openURL(url) }

    case .closed:
      state.closedPushed = state.pushedWork?.items.first
      return .none
    }
  }
}

/// What the chat's agent pushed, above the message field once it has stopped.
struct PushedCard: View {
  let work: PushedWork
  let send: (PushedAction) -> Void
  @State private var showsAll = false

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      ForEach(showsAll ? work.items : Array(work.items.prefix(1))) { item in
        PushedRow(item: item, send: send)
      }
      if work.items.count > 1, !showsAll {
        Button("\(work.items.count - 1) More") { withAnimation { showsAll = true } }
          .font(.footnote.weight(.medium))
          .frame(minHeight: 44)
      }
      if work.access == .signedOut || work.access == .noGitHub {
        Text("Sign in to GitHub on your computer to see checks here.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
    }
    .padding(16)
    .padding(.trailing, 28)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .topTrailing) {
      Button { send(.closed) } label: {
        Image(systemName: "xmark")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: 44, height: 44)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close")
    }
    .openCodeGlass(in: .rect(cornerRadius: 20))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("session-pushed")
  }
}

private struct PushedRow: View {
  let item: PushedBranch
  let send: (PushedAction) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(item.sign.title)
          .font(.footnote.weight(.semibold))
          .foregroundStyle(tint)
        Text(item.title)
          .font(.callout.weight(.medium))
          .lineLimit(2)
        Text("\(item.repo), \(item.files) \(item.files == 1 ? "file" : "files"), +\(item.additions) −\(item.deletions)")
          .font(.footnote)
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }
      .accessibilityElement(children: .combine)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) { buttons }
        VStack(alignment: .leading, spacing: 8) { buttons }
      }
    }
  }

  @ViewBuilder private var buttons: some View {
    if let site = item.site {
      Button("Open Site") { send(.linkTapped(site)) }
        .openCodePrimaryButton()
    }
    if let pull = item.pull {
      if let url = pull.url {
        Button("View Pull Request") { send(.linkTapped(url)) }
          .openCodeSecondaryButton()
      }
    } else if let page = item.page, !item.isStraight {
      Button("Open Pull Request") { send(.linkTapped(page)) }
        .openCodePrimaryButton()
    }
  }

  private var tint: Color {
    switch item.sign {
    case .live, .merged, .reviewed: ThemePalette.done
    case .conflict, .checksFailed, .needsWork: ThemePalette.waiting
    case .closed: ThemePalette.stopped
    case .draft, .checksRunning, .open, .pushed: .secondary
    }
  }
}
