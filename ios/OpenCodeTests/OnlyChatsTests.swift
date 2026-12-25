import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// A computer that lets in only single chats: what starts, forks, archives or
/// deletes one is out of sight, and a chat that is let in opens at once.
@MainActor
struct OnlyChatsTests {
  private let studio = OpenCodeServer(url: "https://relay.test/v1/machines/m1/c", username: "", password: "", name: "Studio")

  private func chat(_ id: String, at seconds: TimeInterval = 1) -> OpenCodeSession {
    OpenCodeSession(id: id, title: id, projectID: "p", directory: "/w", updatedAt: Date(timeIntervalSince1970: seconds))
  }

  private func snapshot(_ chats: [OpenCodeSession], onlyChats: Bool? = true) -> OpenCodeHomeSnapshot {
    OpenCodeHomeSnapshot(projects: [], sessions: chats, activeSessionIDs: [], onlyChats: onlyChats)
  }

  @Test(arguments: [(#""reach":"chats","#, true), (#""reach":"other","#, false), ("", false)])
  func theListSaysHowMuchOfTheComputerIsLetIn(reach: String, onlyChats: Bool) async throws {
    let fixture = WireFixture { request in
      switch request.route {
      case "GET /v1/machines/m1/c/api/info": .json(status: 200, body: "{\(reach)\"version\":\"2.6.1\",\"pid\":1}")
      case "GET /v1/machines/m1/c/api/project": .json(status: 200, body: "[]")
      default: .json(status: 200, body: request.path.hasSuffix("active") ? #"{"data":{}}"# : #"{"data":[]}"#)
      }
    }
    defer { fixture.close() }
    let away = OpenCodeServer(url: "https://\(fixture.host)/v1/machines/m1/c", username: "", password: "")
    #expect(try await OpenCodeClient.liveValue.homeSnapshot(away).onlyChats == onlyChats)
    // It can change while the app runs: every list asks again.
    #expect(try await OpenCodeClient.liveValue.homeSnapshot(away).onlyChats == onlyChats)
    #expect(fixture.requests.filter { $0.path.hasSuffix("/api/info") }.count == 2)
  }

  @Test
  func aRefusalFromAwayIsSaidInWords() async {
    let fixture = WireFixture { _ in .json(status: 403, body: #"{"error":"machine_scope"}"#) }
    defer { fixture.close() }
    await #expect(throws: OpenCodeClientError(message: "The computer doesn’t allow this from away.", statusCode: 403, refusal: "machine_scope")) {
      _ = try await OpenCodeClient.liveValue.getSession(fixture.server, "ses_a")
    }
  }

  @Test
  func aYesReachesThisChatAtMost() {
    #expect(YesReach(onlyChats: false, save: ["rm *"]) == .always)
    #expect(YesReach(onlyChats: false, save: nil) == .always)
    #expect(YesReach(onlyChats: true, save: []) == .chat)
    #expect(YesReach(onlyChats: true, save: ["rm *"]) == .once)
  }

  @Test
  func theNewestChatOpensInsteadOfANewOne() {
    let state = HomeFeature.State(server: studio, snapshot: snapshot([chat("ses_old"), chat("ses_new", at: 9)]))
    #expect(state.onlyChats && state.sessionDetail?.session?.id == "ses_new")
    let whole = HomeFeature.State(server: studio, snapshot: snapshot([chat("ses_old")], onlyChats: nil))
    #expect(!whole.onlyChats && whole.sessionDetail?.isDraft == true)
  }

  @Test
  func anUntouchedDraftGivesWayWhenTheComputerSaysOnlyChats() async {
    let state = HomeFeature.State(server: studio, snapshot: snapshot([], onlyChats: nil))
    #expect(state.sessionDetail?.isDraft == true)
    let opened = chat("ses_a")
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
      $0.openCodeClient.getSession = { _, _ in opened }
      // The chat's further reads start after its messages: not what is tested here.
      $0.openCodeClient.transcript = { _, _, _ in
        try? await Task.sleep(for: .seconds(3600))
        return []
      }
      $0.openCodeClient.events = { _ in AsyncThrowingStream { $0.finish() } }
      $0.openCodeClient.homeSnapshot = { _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "offline") }
      $0.openCodeClient.homeAttention = { _, _, _ in [] }
      $0.openCodeClient.viewSession = { _, _, _ in }
      $0.openCodeClient.sessionFamily = { _, root in .init(sessions: [root], activeSessionIDs: []) }
      $0.openCodeClient.familyPendingRequests = { _, _, _ in .init(permissions: [], forms: []) }
      $0.openCodeClient.pendingInputs = { _, _ in [] }
      $0.openCodeClient.runningShells = { _, _ in [] }
      $0.openCodeClient.runningJobs = { _, _ in [] }
      $0.openCodeClient.modelCatalog = { _, _ in .init(models: [], defaultModel: nil) }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.snapshotRefreshed(snapshot([chat("ses_a")])))
    await store.receive(.sessionTapped("ses_a"))
    #expect(store.state.onlyChats)
    // A list that couldn't say keeps what is known; the whole computer lets go.
    await store.send(.snapshotRefreshed(snapshot([chat("ses_a")], onlyChats: nil)))
    #expect(store.state.onlyChats)
    await store.send(.snapshotRefreshed(snapshot([chat("ses_a")], onlyChats: false)))
    #expect(!store.state.onlyChats)
    await store.skipInFlightEffects(strict: false)
  }

  @Test
  func nothingStartsArchivesOrDeletesAChat() async {
    var state = HomeFeature.State(server: studio, snapshot: snapshot([chat("ses_a")]))
    state.connectionStatus = .connected
    #expect(state.sessionRowMenu(chat("ses_a"), isPinned: false, opensWindows: false) == [[
      .pin(isPinned: false), .rename, .read(isUnread: state.isUnread(chat("ses_a"))),
    ]])
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.newSessionTapped)
    #expect(store.state.sessionDetail?.session?.id == "ses_a")
    await store.send(.deleteSessionTapped("ses_a"))
    #expect(store.state.pendingDeletion == nil)
    await store.skipInFlightEffects(strict: false)
  }

  @Test
  func aNewChatShortcutSaysWhereToStartOne() async {
    var state = AppFeature.State()
    state.home = HomeFeature.State(server: studio, snapshot: snapshot([chat("ses_a")]))
    let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.systemActionReceived(SystemAction(destination: .draft(projectID: nil))))
    #expect(store.state.systemActionError == onlySingleChatsMessage)
    #expect(store.state.home?.sessionDetail?.session?.id == "ses_a")
    await store.skipInFlightEffects(strict: false)
  }

  @Test
  func theGuardOnlyGoesBackToAsking() {
    #expect(GuardMode.choices(from: .ask, onlyChats: false) == GuardMode.allCases)
    #expect(GuardMode.choices(from: .ask, onlyChats: true).isEmpty)
    #expect(GuardMode.choices(from: .big, onlyChats: true) == [.ask, .big])
    #expect(GuardMode.choices(from: .go, onlyChats: true) == [.ask, .go])
  }

  /// `/remote-control off` for this chat: its messages are refused, not lost.
  @Test
  func aMessageToAChatNoLongerLetInSaysSo() async {
    let store = TestStore(initialState: SessionFeature.State(server: studio, session: chat("ses_a"), cachedItems: [])) { SessionFeature() } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.uuid = .incrementing
      $0.continuousClock = TestClock()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.promptFailed(
      sessionID: "ses_a",
      OpenCodeClientError(message: OpenCodeClientError.notFromAwayMessage, statusCode: 403, refusal: "machine_scope"),
      .init(messageID: "msg_1", text: "Ship it", attachments: [], requestEpoch: 1)
    ))
    #expect(store.state.failedSends.map(\.reason) == ["This chat is no longer on your iPhone."])
    await store.skipInFlightEffects(strict: false)
  }
}
