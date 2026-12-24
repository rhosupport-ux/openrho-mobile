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
}
