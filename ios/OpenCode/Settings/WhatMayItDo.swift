import ComposableArchitecture
import SwiftUI

/// Settings › What May It Do: how freely agents work on this computer, and
/// every lasting yes a person gave, each one taken back with a tap.
@Reducer
struct WhatMayItDoFeature {
  @ObservableState
  struct State: Equatable {
    var server: OpenCodeServer
    /// What holds for every chat without its own choice.
    var everywhere: GuardState?
    var grants: [GuardGrant] = []
    var isLoading = false
    var hasLoaded = false
    var error: String?
  }

  nonisolated struct Page: Equatable, Sendable {
    var everywhere: GuardState?
    var grants: [GuardGrant] = []
  }

  enum Action: Equatable, Sendable {
    case task
    case loaded(Result<Page, OpenCodeClientError>)
    case takenBack(GuardGrant)
    case takeBackFailed(GuardGrant, at: Int, OpenCodeClientError)
  }

  @Dependency(\.openCodeClient) var openCodeClient
  @Dependency(\.haptics) var haptics

  nonisolated private enum CancelID { case load }

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        state.isLoading = true
        state.error = nil
        let server = state.server
        return .run { [openCodeClient] send in
          do throws(OpenCodeClientError) {
            // nil: a computer from before this choice; it has no list either.
            guard let everywhere = try await openCodeClient.guardEverywhere(server) else {
              return await send(.loaded(.success(Page())))
            }
            let grants = try await openCodeClient.guardGrants(server)
            await send(.loaded(.success(Page(everywhere: everywhere, grants: grants))))
          } catch {
            await send(.loaded(.failure(error)))
          }
        }
        .cancellable(id: CancelID.load, cancelInFlight: true)

      case let .loaded(.success(page)):
        state.isLoading = false
        state.hasLoaded = true
        state.everywhere = page.everywhere
        state.grants = page.grants
        return .none

      case let .loaded(.failure(error)):
        state.isLoading = false
        state.error = error.message
        return .none

      case let .takenBack(grant):
        guard let index = state.grants.firstIndex(of: grant) else { return .none }
        state.grants.remove(at: index)
        state.error = nil
        haptics.play(.tap)
        let server = state.server
        return .run { [openCodeClient] send in
          do throws(OpenCodeClientError) {
            try await openCodeClient.removeGuardGrant(server, grant.id)
          } catch {
            // Gone already is what was asked for.
            guard error.statusCode != 404 else { return }
            await send(.takeBackFailed(grant, at: index, error))
          }
        }

      case let .takeBackFailed(grant, index, error):
        // It still holds on the computer, so it has to stand here again.
        if !state.grants.contains(where: { $0.id == grant.id }) {
          state.grants.insert(grant, at: min(index, state.grants.count))
        }
        state.error = error.message
        haptics.play(.error)
        return .none
      }
    }
  }
}

extension GuardGrant {
  /// Where it holds, in a person's words.
  var place: String {
    switch GuardScope(rawValue: scope) {
    case .chat: "In one chat"
    case .folder: folder.map { "In the folder \(GuardWords.lastName($0))" } ?? "In one folder"
    case .server: target.map { "On \($0)" } ?? "On one server"
    case .connector: target.map { "With \($0)" } ?? "With one connector"
    case .everywhere: "Everywhere on this computer"
    case nil: "On this computer"
    }
  }
}

struct WhatMayItDoView: View {
  @State private var store: StoreOf<WhatMayItDoFeature>

  init(server: OpenCodeServer) {
    _store = State(initialValue: Store(initialState: WhatMayItDoFeature.State(server: server)) {
      WhatMayItDoFeature()
    })
  }

  var body: some View {
    List {
      if let everywhere = store.everywhere {
        Section {
          LabeledContent {
            Text(everywhere.now.mode.title)
          } label: {
            Label("Every Chat", systemImage: everywhere.now.mode.symbol)
          }
          .accessibilityIdentifier("may-do-everywhere")
        } footer: {
          Text("Change it for one chat in that chat’s menu. For every chat, change it at your computer.")
        }

        Section {
          ForEach(store.grants) { grant in
            GuardGrantRow(grant: grant) { store.send(.takenBack(grant), animation: .default) }
          }
          if store.grants.isEmpty {
            Text("Nothing yet. It asks you each time.")
              .foregroundStyle(.secondary)
          }
        } header: {
          Text("Always Allowed")
        } footer: {
          if let error = store.error {
            Text(error).foregroundStyle(ThemePalette.stopped)
          } else if !store.grants.isEmpty {
            Text("Take one back, and it asks you again.")
          }
        }
      }
    }
    .overlay {
      if store.everywhere == nil {
        if let error = store.error {
          ContentUnavailableView {
            Label("Couldn’t Load What It May Do", systemImage: "exclamationmark.triangle")
          } description: {
            Text(error)
          } actions: {
            Button("Try Again") { store.send(.task) }
          }
        } else if store.hasLoaded {
          ContentUnavailableView(
            "Update OpenRho on Your Computer",
            systemImage: "desktopcomputer",
            description: Text("Its version doesn’t have this list yet.")
          )
        } else {
          ProgressView()
        }
      }
    }
    .listSectionSpacing(.compact)
    .navigationTitle("What May It Do")
    .screenName("Settings › What May It Do")
    .navigationBarTitleDisplayMode(.inline)
    .task { store.send(.task) }
    .refreshable { await store.send(.task).finish() }
  }
}

private struct GuardGrantRow: View {
  let grant: GuardGrant
  let onTakeBack: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(grant.allows)
          .font(.body)
        Text(grant.place)
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      Button("Take Back", action: onTakeBack)
        .buttonStyle(.borderless)
        .frame(minHeight: 44)
        .accessibilityLabel("Take Back \(grant.allows)")
        .accessibilityIdentifier("may-do-take-back-\(grant.id)")
    }
    .accessibilityElement(children: .contain)
  }
}
