import ComposableArchitecture
import Foundation

/// The RHOBEAR account (`AccountFeature`) over the app's servers: a computer
/// picked there connects like any saved server, and signing out forgets the
/// servers that session signed in.
extension AppFeature {
  var accountRequests: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .home(.accountRequested):
        return .send(.account(.opened))

      case let .account(.delegate(.connect(server))):
        let server = server.keepingLocalSettings(of: state.knownServers)
        guard state.home != nil else { return selectServer(server, &state, pairing: .first(server, among: state.knownServers)) }
        return switchServer(to: server, &state)

      case let .account(.machinesLoaded(account, result)):
        // Another account's late answer changes nothing.
        guard let link = state.chatLink, [account, nil].contains(state.account.account) else { return .none }
        let problem: String?
        switch result {
        case let .success(machines):
          @Dependency(\.rhobearAccount) var client
          let servers = machines.map { client.server($0, account) }
          if let server = servers.first(where: { SessionDirectory.serverKey(for: $0.persistenceID) == link.serverKey }) {
            state.chatLink = nil
            state.account.isPresented = false
            return open(link, on: server.keepingLocalSettings(of: state.knownServers), &state)
          }
          problem = computerNotInAccountMessage
        case let .failure(error):
          // The session ended: the sign-in shows, and the chat opens after it.
          if error.isSignedOut { return state.account.isPresented ? .none : .send(.account(.opened)) }
          problem = state.account.error
        }
        // The open sheet says it, and signing in to the right account there still opens the chat.
        if state.account.isPresented {
          state.account.error = problem
        } else {
          state.chatLink = nil
          state.systemActionError = problem
        }
        return .none

      case .account(.dismissed):
        state.chatLink = nil
        return .none

      case .account(.signInFinished(_, .success)):
        return state.home == nil ? .none : .send(.home(.settings(.thinkingSyncRequested)))

      case .account(.delegate(.signedOut)):
        var seen: Set<String> = []
        let forgotten = state.knownServers.filter {
          RhobearAccountClient.isSignedIn($0) && seen.insert($0.persistenceID).inserted
        }
        var effects: [Effect<Action>] = []
        // The open computer went with the session: leave its Home for the servers still saved.
        if let open = state.home?.server, RhobearAccountClient.isSignedIn(open) {
          state.home = nil
          effects.append(cancelConnection(&state))
        }
        effects += forgotten.map { .send(.serverDeleted($0)) }
        return .merge(effects)

      default:
        return .none
      }
    }
  }

  /// A link to a chat on a computer not saved here: found among the account's computers, after signing in if needed.
  func findComputer(for link: SystemAction, _ state: inout State) -> Effect<Action> {
    state.systemActionError = nil
    state.chatLink = link
    return .send(state.account.account == nil ? .account(.opened) : .account(.refreshed))
  }

  /// Connects as a tap in the account's list does; the chat opens once its list is there.
  private func open(_ link: SystemAction, on server: OpenCodeServer, _ state: inout State) -> Effect<Action> {
    state.pendingNotification = nil
    state.pendingSystemAction = link
    guard state.home != nil else {
      return selectServer(server, &state, preservingPending: true, pairing: .first(server, among: state.knownServers))
    }
    return switchServer(to: server, &state, preservingPending: true)
  }
}
