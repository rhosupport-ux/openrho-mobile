import ComposableArchitecture
import Foundation

/// Server Flow (OC-582, graduated in p217): a switch from the drawer keeps
/// the Home it left, and goes back to it on its own when the server fails or
/// doesn't answer in `ServerFlowTunables.timeout`, leaving a note.
extension AppFeature {
  func switchServer(
    to server: OpenCodeServer,
    _ state: inout State,
    preservingPending: Bool = false
  ) -> Effect<Action> {
    guard let home = state.home else { return .none }
    state.home?.serverSwitchNote = nil
    // Picking the server in use while another connects turns back.
    if home.server.persistenceID == server.persistenceID {
      return home.switchingTo == nil ? .none : switchBack(&state, reason: nil)
    }
    if home.switchingTo?.persistenceID == server.persistenceID { return .none }
    // A switch that fails leaves the picker offering the way back.
    state.returnServer = home.server
    let keepsHome = state.keepsHome(switchingTo: server)
    let connecting = selectServer(server, &state, preservingPending: preservingPending, keepingHome: keepsHome)
    guard keepsHome, let attempt = state.connectionAttempt else { return connecting }
    state.connectionAttempt?.switchesBack = true
    let seconds = ServerFlowTunables.timeout.value
    let clock = clock
    return .merge(
      connecting,
      .run { send in
        try await clock.sleep(for: .seconds(seconds))
        await send(.serverSwitchTimedOut(attemptID: attempt.id))
      }
      .cancellable(id: CancelID.switchTimeout, cancelInFlight: true)
    )
  }

  /// A chat, or a new one, on a saved computer or one of the account's: it
  /// opens once the switch is there, and is forgotten when the switch goes back.
  func open(_ destination: SystemAction.Destination, on server: OpenCodeServer, _ state: inout State) -> Effect<Action> {
    let key = SessionDirectory.serverKey(for: server.persistenceID)
    let action = SystemAction(serverKey: key, destination: destination)
    if state.home?.server.persistenceID == server.persistenceID { return .send(.systemActionReceived(action)) }
    state.pendingNotification = nil
    state.pendingSystemAction = action
    guard state.home != nil else {
      return selectServer(server, &state, preservingPending: true, pairing: .first(server, among: state.knownServers))
    }
    return switchServer(to: server, &state, preservingPending: true)
  }

  func serverSwitchTimedOut(_ attemptID: Int, _ state: inout State) -> Effect<Action> {
    guard state.connectionAttempt?.id == attemptID, state.connectionAttempt?.switchesBack == true else { return .none }
    AppLog.network.notice("Server switch timed out attempt=\(attemptID)")
    return switchBack(&state, reason: .timedOut(ServerFlowTunables.timeout.value))
  }

  /// A failed switch's error, as the note's reason.
  func switchBack(_ state: inout State, after error: OpenCodeClientError) -> Effect<Action> {
    let rejected = error.statusCode == HomeFeature.State.credentialsRejectedStatus
    AppLog.network.notice("Server switch failed status=\(error.statusCode ?? 0), switching back")
    return switchBack(&state, reason: rejected ? .signInFailed : .unreachable)
  }

  /// Ends the switch and keeps the Home it left. With a reason, it went
  /// back on its own: the note says why, and the menu marks the server.
  func switchBack(_ state: inout State, reason: ServerSwitchNote.Reason?) -> Effect<Action> {
    guard let home = state.home, let target = home.switchingTo else { return .none }
    state.connectionAttempt = nil
    state.connection = .connected
    state.returnServer = nil
    if state.pendingSystemAction?.serverKey == SessionDirectory.serverKey(for: target.persistenceID) {
      state.pendingSystemAction = nil
    }
    state.load(home.server)
    // The target's health check remembered it as the server to reopen.
    if state.savedServer?.persistenceID != home.server.persistenceID {
      state.$savedServer.withLock { $0 = home.server }
    }
    state.home?.switchingTo = nil
    if let reason {
      let note = ServerSwitchNote(server: target, returnedTo: home.server.friendlyName, reason: reason)
      state.home?.serverSwitchNote = note
      state.home?.serverReachability[target.persistenceID] = note.reachability
    }
    return .merge(.cancel(id: CancelID.health), .cancel(id: CancelID.home), .cancel(id: CancelID.switchTimeout))
  }
}
