import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Chat beside Code on the phone: the tabs, the first look, and New Chat's side.
@MainActor
struct ChatSideHomeTests {
  private let server = OpenCodeServer(url: "http://localhost:9", username: "", password: "")

  private func session(_ id: String, agent: String?, parentID: String? = nil, updated: TimeInterval = 10) -> OpenCodeSession {
    OpenCodeSession(
      id: id, title: id, projectID: "p", directory: "/home/me",
      updatedAt: Date(timeIntervalSince1970: updated), parentID: parentID, agent: agent
    )
  }

  private func home(
    _ sessions: [OpenCodeSession],
    knowsChat: Bool = true,
    side: ChatSide? = nil,
    loaded: Bool = true,
    connected: Bool = true,
    defaultDirectory: String? = "/home/me"
  ) -> HomeFeature.State {
    var state = HomeFeature.State(
      server: server,
      snapshot: OpenCodeHomeSnapshot(projects: [], sessions: sessions, activeSessionIDs: []),
      loaded: loaded
    )
    state.hasConnected = connected
    state.defaultDirectory = defaultDirectory
    state.chatSide = side
    state.sessionDetail?.primaryAgents = knowsChat ? [.init(name: "chat", mode: "primary")] : []
    return state
  }

  @Test func anOldComputerShowsNoTabsAndKeepsTodaysList() {
    var state = home([session("a", agent: "build"), session("c", agent: nil)], knowsChat: false, side: .chat)
    #expect(state.chatSides == [.code])
    #expect(state.activeChatSide == .code)
    #expect(state.visibleSessions.map(\.id).sorted() == ["a", "c"])
    let draft = state.openNewChat(reason: "test")
    #expect(draft.chatSide == nil)
    #expect(draft.chatHome == nil)
  }

  /// A chat opened just now has not read the agent list yet: the tabs stay.
  @Test func theTabsStayWhileAnOpenedChatReadsItsAgents() {
    var state = home([session("a", agent: "build")], knowsChat: true)
    state.noteChatAgent()
    state.sessionDetail?.primaryAgents = []
    state.noteChatAgent()
    #expect(state.chatSides == [.chat, .code])
    state.sessionDetail?.primaryAgents = [.init(name: "build", mode: "primary")]
    state.noteChatAgent()
    #expect(state.chatSides == [.code])
  }

  /// A chat opened at launch has no agent chip, and the Chat side shows none: the computer is asked on connect.
  @Test func theComputersOwnListShowsTheTabsWhileNoChatReadsOne() {
    var state = home([session("a", agent: "build")], knowsChat: false)
    state.sessionDetail?.primaryAgents = []
    let agents: [OpenCodeAutocompleteAgent] = [.init(name: "build", mode: "primary"), .init(name: "chat", mode: "primary")]
    state.noteComputerAgents(agents, server: "another computer")
    #expect(state.chatSides == [.code])
    state.noteComputerAgents(agents, server: state.server.persistenceID)
    #expect(state.chatSides == [.chat, .code])
    state.noteComputerAgents([], server: state.server.persistenceID)
    #expect(state.chatSides == [.chat, .code])
    state.noteComputerAgents([agents[0]], server: state.server.persistenceID)
    #expect(state.chatSides == [.code])
  }

  /// The Settings default is for Code: a Chat chat is made with the chat agent and keeps it.
  @Test func theDefaultAgentNeverTakesAChatOver() {
    var draft = home([], knowsChat: true).sessionDetail
    draft?.agentSelection.$defaultAgentID.withLock { $0 = "plan" }
    #expect(draft?.sendAgent == "plan")
    draft?.chatSide = .chat
    #expect(draft?.sendAgent == nil)
    #expect(draft?.currentAgentID == "chat")
  }

  @Test func eachSideListsOnlyItsOwnChats() {
    let state = home([session("a", agent: "build"), session("b", agent: "chat"), session("c", agent: nil)], side: .chat)
    #expect(state.chatSides == [.chat, .code])
    #expect(state.visibleSessions.map(\.id) == ["b"])
    var code = state
    code.chatSide = .code
    #expect(code.visibleSessions.map(\.id).sorted() == ["a", "c"])
  }

  @Test func pinnedOpenGroupedAndSearchedChatsStayInsideTheSide() {
    let chat = session("chat1", agent: "chat", updated: 30)
    let code = session("code1", agent: "build", updated: 20)
    var state = home([chat, code], side: .chat)
    state.pinnedSessionKeys = ["\(server.persistenceID)|chat1", "\(server.persistenceID)|code1"]
    state.openSessionKeys = ["\(server.persistenceID)|code1", "\(server.persistenceID)|chat1"]
    state.search = "chat"
    state.sessionPages.search = SessionSearch(query: "chat", results: [chat, code])
    #expect(state.drawerSessions.pinned.map(\.id) == ["chat1"])
    #expect(state.visibleSessions.map(\.id) == ["chat1"])
    // The pins are shared with every test.
    state.pinnedSessionKeys = []
  }

  @Test func theFirstLookHasFourCases() {
    let codeChat = home([session("a", agent: "build")], side: nil)
    #expect(codeChat.firstLookChatSide == .code)
    #expect(codeChat.activeChatSide == .code)

    let onlyChat = home([session("b", agent: "chat")], side: nil)
    #expect(onlyChat.firstLookChatSide == .chat)

    let notRead = home([session("a", agent: "build")], side: nil, loaded: false)
    #expect(notRead.firstLookChatSide == nil)

    let unreachable = home([session("a", agent: "build")], side: nil, connected: false)
    #expect(unreachable.firstLookChatSide == nil)
  }

  @Test func newChatFollowsTheSideThatStandsOpen() {
    var state = home([session("a", agent: "build")], side: .chat)
    let chatDraft = state.openNewChat(reason: "test")
    #expect(chatDraft.chatSide == .chat)
    #expect(chatDraft.chatHome == "/home/me")
    #expect(chatDraft.draftProject == nil)

    state.chatSide = .code
    let codeDraft = state.openNewChat(reason: "test")
    #expect(codeDraft.chatSide == nil)
    #expect(codeDraft.chatHome == nil)
  }

  @Test func aProjectInsteadOfAHomeFolderOffersNoChatNewChat() {
    var state = home([session("a", agent: "build")], side: .chat, defaultDirectory: "/home/me/code")
    #expect(state.chatHomeFolder == nil)
    let draft = state.openNewChat(reason: "test")
    #expect(draft.chatSide == nil)
  }

  @Test func aChatOpenedFromAnywhereMovesTheSide() {
    let state = home([session("a", agent: "build"), session("b", agent: "chat")], side: .code)
    #expect(state.chatSideAfterOpening(session("b", agent: "chat")) == .chat)
    #expect(state.chatSideAfterOpening(session("a", agent: "build")) == .code)
    #expect(state.chatSideAfterOpening(session("c", agent: "build", parentID: "b")) == .chat)
    var old = state
    old.sessionDetail = nil
    old.sessions = [session("a", agent: "build")]
    #expect(old.chatSideAfterOpening(session("a", agent: "build")) == nil)
  }

  @Test func thisPhoneChatsStandOnTheChatSideWhenTheTabsAreThere() {
    let phone = OpenCodeServer(url: OpenCodeServer.thisPhone.url, username: "", password: "")
    let local = session("local", agent: nil)
    var state = home([local], side: .chat)
    state.server = phone
    #expect(state.side(of: local) == .chat)
    #expect(state.visibleSessions.map(\.id) == ["local"])
    state.sessionDetail?.primaryAgents = []
    #expect(state.visibleSessions.map(\.id) == ["local"])
  }

  @Test func tappingASideRemembersIt() async {
    let state = home([session("a", agent: "build"), session("b", agent: "chat")], side: .code)
    let store = TestStore(initialState: state) { HomeFeature() }
    await store.send(.chatSideTapped(.chat)) {
      $0.chatSide = .chat
      $0.chatAgentServer = $0.server.persistenceID
    }
    #expect(store.state.chatSide == .chat)
    #expect(store.state.storedChatSide == "chat")
  }
}
