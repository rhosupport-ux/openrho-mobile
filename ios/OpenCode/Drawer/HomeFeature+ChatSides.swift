import Foundation

/// Chat beside Code on the phones: which side a chat is on, which sides the computer has, the
/// side the first look lands on, and the draft New Chat opens. The desktop's
/// `chat-side-model.ts` holds the same rules; `ChatSideModel.swift` holds the pure part.
extension HomeFeature.State {
  /// The sides the computer in use has: Chat and Code when it lists the chat agent, Code alone
  /// when it does not. The open composer's agents are the list read already; a chat session's
  /// own agent says it too.
  var chatSides: [ChatSide] {
    let agents = sessionDetail?.primaryAgents ?? []
    let knowsChat = agents.contains { $0.id == ChatSideModel.chatAgent }
      || chatAgentServer == server.persistenceID
      || sessions.contains { $0.agent == ChatSideModel.chatAgent }
    return ChatSideModel.sides(knowsChat: knowsChat)
  }

  /// Whether the list holds a root chat that is not a Chat chat.
  var hasCodeChat: Bool {
    sessions.contains { $0.parentID == nil && side(of: $0) == .code }
  }

  /// The side the first look chooses, or nil while the list is not read or the computer is out of reach.
  var firstLookChatSide: ChatSide? {
    guard chatSides.count > 1, snapshotLoaded, hasConnected else { return nil }
    return ChatSideModel.firstSide(hasCodeChat: hasCodeChat)
  }

  /// The side the drawer shows: the chosen one, else the first look, else Code as the app always was.
  var activeChatSide: ChatSide {
    chatSides.count > 1 ? (chatSide ?? firstLookChatSide ?? .code) : .code
  }

  /// The home folder a Chat chat can start under; nil when the computer's default folder is a project.
  var chatHomeFolder: String? { ChatSideModel.chatHome(defaultDirectory) }

  /// The side a chat is on. A helper's chat is where its parent is; This phone's chats stand in
  /// Chat while the tabs are there.
  func side(of session: OpenCodeSession) -> ChatSide {
    if server.isThisPhone { return .chat }
    var current = session
    var seen: Set<String> = []
    while true {
      guard seen.insert(current.id).inserted else { return ChatSideModel.side(of: current.agent) }
      guard let parentID = current.parentID, let parent = sessions.first(where: { $0.id == parentID }) else {
        return ChatSideModel.side(of: current.agent)
      }
      current = parent
    }
  }

  /// The side a chat opened now moves the drawer to, or nil on a computer without the chat agent.
  func chatSideAfterOpening(_ session: OpenCodeSession) -> ChatSide? {
    let opened = side(of: session)
    // A chat the computer runs with the chat agent proves it knows it.
    if opened == .chat { return .chat }
    return chatSides.count > 1 ? opened : nil
  }

  /// The draft New Chat opens: on the Chat side in the home folder, with no folder to pick and
  /// the chat agent; on Code as today. A Chat side whose home folder is not a home folder starts
  /// no chat rather than guessing.
  mutating func openNewChat(reason: String, directory: String? = nil) -> SessionFeature.State {
    if chatSides.count > 1, activeChatSide == .chat {
      if let home = chatHomeFolder {
        return makeDraft(reason: reason, chatSide: .chat, chatHome: home)
      }
      // No home folder to start a chat under: today's Code draft, and the drawer says Code.
      chatSide = .code
      return makeDraft(directory: directory, reason: reason)
    }
    return makeDraft(directory: directory, reason: reason)
  }

  /// Keeps whether this computer lists the chat agent: a chat opened after that has not read the
  /// list yet. An empty list is one not read, and says nothing.
  mutating func noteChatAgent() {
    guard let agents = sessionDetail?.primaryAgents, !agents.isEmpty else { return }
    let knows = agents.contains { $0.id == ChatSideModel.chatAgent } ? server.persistenceID : nil
    if chatAgentServer != knows { chatAgentServer = knows }
  }

  /// The list the computer gave on connect, for when no chat has read one. An answer of the computer before says nothing.
  mutating func noteComputerAgents(_ agents: [OpenCodeAutocompleteAgent], server serverID: String) {
    guard serverID == server.persistenceID, !agents.isEmpty else { return }
    chatAgentServer = agents.contains { $0.id == ChatSideModel.chatAgent } ? serverID : nil
  }

  /// The side the first look stores, once, when the list is read and nobody chose yet.
  mutating func noteFirstChatSide() {
    guard chatSide == nil, let first = firstLookChatSide else { return }
    chatSide = first
  }
}
