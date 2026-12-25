import ComposableArchitecture
import Foundation

/// The Chat side's connectors for one chat, and the choices a chat keeps before its first message.
nonisolated struct ChatConnectorsState: Equatable, Sendable {
  var read: ChatConnectors?
  var isLoading = false
  /// The computer refused the read or has no such route: the + menu shows no Connectors.
  var hidden = false
  /// Connectors turned on before the first message, in the order they were chosen.
  var draft: [String] = []
  /// A connector whose setting failed, by the computer's name for it.
  var failed: String?
}

extension SessionFeature.State {
  var isChatSide: Bool { chatSide == .chat }

  /// Whether the + menu offers Connectors: a Chat chat, on a computer that answered.
  var chatConnectorsVisible: Bool { isChatSide && !chatConnectors.hidden }

  /// The connectors the menu shows: the computer's list, with a new chat's choices turned on.
  var chatConnectorsShown: ChatConnectors? {
    guard let read = chatConnectors.read else { return nil }
    guard session == nil else { return read }
    return chatConnectors.draft.reduce(read) { turned($0, server: $1, on: true) }
  }

  /// The agent a new session on this screen is created with: the chat agent on the Chat side.
  var newSessionAgent: String? { isChatSide ? ChatSideModel.chatAgent : nil }

  /// The Chat folder a new session is made in, once its ID is known; nil for Code.
  func chatSessionFolder(sessionID: String, day: Date) -> String? {
    guard isChatSide, let chatHome else { return nil }
    return ChatSideModel.chatFolder(home: chatHome, day: day, id: sessionID)
  }
}

/// The line an older computer's refusal shows, or nil for every other failure.
nonisolated func chatRefusalMessage(_ error: OpenCodeClientError) -> String? {
  error.refusal == "machine_scope" ? "This computer doesn’t take new chats from away. Start it there, or update OpenRho on it." : nil
}

nonisolated extension OpenCodeClient {
  /// Creates a session with its side's agent, or as today when there is none.
  func createTabsSession(
    _ server: OpenCodeServer,
    _ directory: String,
    _ id: String?,
    _ agent: String?
  ) async throws(OpenCodeClientError) -> OpenCodeSession {
    guard let agent else { return try await createSession(server, directory, id) }
    if let create = createSessionAsAgent { return try await create(server, directory, id, agent) }
    return try await createSession(server, directory, id)
  }
}

extension SessionFeature {
  func reduceChatConnectors(_ state: inout State, _ action: Action) -> Effect<Action> {
    switch action {
    case .chatConnectorsRequested:
      guard state.isChatSide, !state.chatConnectors.isLoading, !state.chatConnectors.hidden else { return .none }
      let server = state.server
      let directory = state.effectiveDirectory
      let sessionID = state.session?.id
      let client = openCodeClient
      state.chatConnectors.isLoading = true
      return .run { send in
        do throws(OpenCodeClientError) {
          await send(.chatConnectorsResponse(.success(try await client.chatConnectors(server, directory, sessionID))))
        } catch {
          await send(.chatConnectorsResponse(.failure(error)))
        }
      }
      .cancellable(id: CancelID.chatConnectors, cancelInFlight: true)

    case let .chatConnectorsResponse(result):
      switch result {
      case let .success(read):
        state.chatConnectors.read = read
        state.chatConnectors.isLoading = false
        state.chatConnectors.hidden = false
      case .failure:
        state.chatConnectors.read = nil
        state.chatConnectors.isLoading = false
        state.chatConnectors.hidden = true
      }
      return .none

    case let .chatConnectorToggled(server, on):
      guard state.isChatSide else { return .none }
      guard let sessionID = state.session?.id else {
        var draft = state.chatConnectors.draft
        if on {
          draft.removeAll { $0 == server }
          draft.append(server)
        } else {
          draft.removeAll { $0 == server }
        }
        state.chatConnectors.draft = draft
        state.chatConnectors.failed = nil
        return .none
      }
      guard let before = state.chatConnectors.read else { return .none }
      // Turned off since a message failed: its retry doesn't turn it on again.
      if !on, state.failedSends.contains(where: { $0.pending.connectors.contains(server) }) {
        for id in state.failedSends.ids { state.failedSends[id: id]?.pending.connectors.removeAll { $0 == server } }
        // Kept again, all of them in their order: after a restart they come back from there.
        for failed in state.failedSends {
          undeliveredPrompts.keep(failed.pending, reason: failed.reason, serverKey: state.server.persistenceID, sessionID: sessionID)
        }
      }
      let directory = state.effectiveDirectory
      let client = openCodeClient
      let openCodeServer = state.server
      state.chatConnectors.read = turned(before, server: server, on: on)
      state.chatConnectors.failed = nil
      return .run { send in
        do throws(OpenCodeClientError) {
          try await client.setChatConnector(openCodeServer, directory, sessionID, server, on)
          await send(.chatConnectorSet(server: server, on: on, error: nil))
        } catch {
          await send(.chatConnectorSet(server: server, on: on, error: error))
        }
      }
      .cancellable(id: CancelID.chatConnector(server), cancelInFlight: true)

    case let .chatConnectorSet(server, on, error):
      if error == nil {
        state.chatConnectors.failed = nil
      } else {
        if let read = state.chatConnectors.read {
          state.chatConnectors.read = turned(read, server: server, on: !on)
        }
        state.chatConnectors.failed = server
      }
      return .none

    default:
      return .none
    }
  }
}
