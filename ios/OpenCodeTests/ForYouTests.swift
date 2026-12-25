import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// For You: the cards a session's agent puts up (`metadata.forYou`), and the
/// Catch Up that becomes their feed on a server that offers them (OpenRho 2.6).
@MainActor
struct ForYouTests {
  let server = OpenCodeServer(url: "http://localhost:9", username: "", password: "")

  func card(
    _ id: String,
    session: String,
    title: String = "Something to see",
    asks: Bool = false,
    choices: [ForYouCard.Choice] = [],
    text: String? = "The thing itself."
  ) -> ForYouCard {
    ForYouCard(id: id, sessionID: session, time: 1_000, title: title, text: text, asks: asks, choices: choices)
  }

  func session(
    _ id: String,
    updated: TimeInterval,
    idle: Int64 = 2_000,
    viewed: Int64 = 1_000,
    parent: String? = nil,
    forYou: ForYouCard? = nil
  ) -> OpenCodeSession {
    OpenCodeSession(
      id: id, title: id, projectID: "p", directory: "/project",
      updatedAt: Date(timeIntervalSince1970: updated), idleMilliseconds: idle, viewedMilliseconds: viewed,
      parentID: parent, forYou: forYou
    )
  }

  /// A Home on a server that offers For You, holding `sessions`.
  func home(listing sessions: [OpenCodeSession], attention: Set<String> = [], offersForYou: Bool = true) -> HomeFeature.State {
    withDependencies {
      $0.defaultInMemoryStorage = InMemoryStorage()
      $0.defaultFileStorage = .inMemory
    } operation: {
      var state = HomeFeature.State(
        server: server,
        snapshot: .init(projects: [], sessions: sessions, activeSessionIDs: [])
      )
      state.attentionSessionIDs = attention
      state.offersForYou = offersForYou
      return state
    }
  }

  struct Update: Equatable {
    var sessionID: String
    var cardID: String
    var restored: ForYouCard?
  }

  func store(_ state: HomeFeature.State, updates: LockIsolated<[Update]> = .init([])) -> TestStoreOf<HomeFeature> {
    let sessions = state.sessions
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      $0.defaultInMemoryStorage = InMemoryStorage()
      $0.defaultFileStorage = .inMemory
      $0.continuousClock = ImmediateClock()
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.openCodeClient.viewSession = { _, _, _ in }
      $0.openCodeClient.updateForYou = { _, sessionID, cardID, restored in
        updates.withValue { $0.append(Update(sessionID: sessionID, cardID: cardID, restored: restored)) }
      }
      $0.openCodeClient.getSession = { _, id in
        sessions.first { $0.id == id } ?? OpenCodeSession(
          id: id, title: id, projectID: "p", directory: "/project", updatedAt: Date(timeIntervalSince1970: 20)
        )
      }
      $0.openCodeClient.transcript = { _, _, _ in [] }
      $0.openCodeClient.sessionFamily = { _, root in .init(sessions: [root], activeSessionIDs: []) }
      $0.openCodeClient.runningShells = { _, _ in [] }
      $0.openCodeClient.modelCatalog = { _, _ in .init(models: [], defaultModel: nil) }
      $0.openCodeClient.familyPendingRequests = { _, _, _ in .init(permissions: [], forms: []) }
      $0.openCodeClient.pendingInputs = { _, _ in [] }
      $0.openCodeClient.homeAttention = { _, _, _ in [] }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  // MARK: The card as the server writes it

  @Test
  func aCardComesWithTheSessionAndReadsItsOwnWords() throws {
    let json = #"""
    {"id":"ses_1","projectID":"p","title":"Card","time":{"updated":1000},"location":{"directory":"/p"},
     "metadata":{"forYou":{"id":"card_1","sessionID":"ses_1","time":5,"title":"Look here",
     "text":"The page is up.","asks":false,"files":[{"path":"/tmp/shot.png","mime":"image/png"}],
     "page":"https://example.com"}}}
    """#
    let payload = try JSONDecoder().decode(OpenCodeClient.SessionPayload.self, from: Data(json.utf8))
    let session = OpenCodeClient.session(from: payload)
    let card = try #require(session.forYou)
    #expect(card.id == "card_1")
    #expect(card.title == "Look here")
    #expect(!card.asks)
    #expect(card.markdown == "The page is up.\n\n![shot.png](</tmp/shot.png>)\n\n<https://example.com>")
  }

  @Test
  func aCardThisBuildCannotReadNeverSpoilsTheSession() throws {
    let json = #"""
    {"id":"ses_1","projectID":"p","title":"Card","time":{"updated":1000},"location":{"directory":"/p"},
     "metadata":{"forYou":{"id":5,"title":false}}}
    """#
    let payload = try JSONDecoder().decode(OpenCodeClient.SessionPayload.self, from: Data(json.utf8))
    let session = OpenCodeClient.session(from: payload)
    #expect(session.id == "ses_1")
    #expect(session.forYou == nil)
  }

  @Test
  func aChildOrForkThatInheritedTheCardDoesNotShowIt() throws {
    let json = #"""
    {"id":"ses_child","projectID":"p","title":"Child","time":{"updated":1000},"location":{"directory":"/p"},
     "metadata":{"forYou":{"id":"card_1","sessionID":"ses_parent","time":5,"title":"Look here","asks":false}}}
    """#
    let payload = try JSONDecoder().decode(OpenCodeClient.SessionPayload.self, from: Data(json.utf8))
    #expect(OpenCodeClient.session(from: payload).forYou == nil)
  }

  @Test
  func theLiveEventCarriesTheCardAndItsRemoval() throws {
    let made = #"""
    {"type":"session.metadata.updated","data":{"sessionID":"ses_1","metadata":{"forYou":
    {"id":"card_1","sessionID":"ses_1","time":5,"title":"Look here","asks":true,
    "choices":[{"label":"Ship it","detail":"Goes out today"},{"label":"Wait"}]}}}}
    """#
    let decoded = try OpenCodeClient.decodeStreamFrame(Data(made.utf8), decoder: JSONDecoder())
    let event = try #require(decoded)
    guard case let .forYouChanged(sessionID, card) = event else {
      Issue.record("A card's event reads as a card")
      return
    }
    #expect(sessionID == "ses_1")
    #expect(card?.id == "card_1")
    #expect(card?.asks == true)
    #expect(card?.choices.map(\.label) == ["Ship it", "Wait"])

    let removed = #"{"type":"session.metadata.updated","data":{"sessionID":"ses_1","metadata":{}}}"#
    #expect(try OpenCodeClient.decodeStreamFrame(Data(removed.utf8), decoder: JSONDecoder())
      == .forYouChanged(sessionID: "ses_1", card: nil))
  }

  // MARK: The drawer and Catch Up

  @Test
  func anOlderServerKeepsCatchUpAsItWas() async {
    // A read session holding a card: on a server without For You it is no news.
    let showing = session(
      "showing", updated: 10, idle: 1_000, viewed: 1_000, forYou: card("card_1", session: "showing")
    )
    let unread = session("unread", updated: 5)
    let state = home(listing: [showing, unread], offersForYou: false)
    let store = store(state)
    #expect(store.state.catchUpSessions.map(\.id) == ["unread"])
    #expect(store.state.catchUpCardKind == .chat)

    await store.send(.catchUpTapped)
    #expect(store.state.catchUp?.queue == ["unread"])
    await store.send(.catchUpCardDismissed(sessionID: "unread", .keepUnread))
    #expect(store.state.catchUpSessions.map(\.id) == ["unread"])
    await store.finish()
  }

  @Test
  func onlyACardOrAWaitingSessionJoinsForYou() {
    let showing = session("showing", updated: 10, forYou: card("card_1", session: "showing"))
    let waiting = session("waiting", updated: 5, idle: 1_000, viewed: 1_000)
    let read = session("read", updated: 40, idle: 1_000, viewed: 1_000)
    let state = home(listing: [showing, waiting, read], attention: ["waiting"])
    #expect(state.catchUpSessions.map(\.id) == ["waiting", "showing"])
    // A question comes before something to look at, however new that is.
    let asking = session("asking", updated: 5, forYou: card("card_2", session: "asking", asks: true))
    #expect(home(listing: [showing, asking]).catchUpSessions.map(\.id) == ["asking", "showing"])
  }

  @Test
  func aCardThatAsksCannotBeMarkedDone() async {
    let asking = session(
      "asking", updated: 10,
      forYou: card("card_1", session: "asking", asks: true, choices: [
        .init(label: "Ship it", detail: nil), .init(label: "Wait", detail: nil),
      ])
    )
    let updates = LockIsolated<[Update]>([])
    let store = store(home(listing: [asking]), updates: updates)

    await store.send(.catchUpTapped)
    #expect(store.state.catchUpCardKind == .asks)
    #expect(store.state.sessionDetail?.shownForYou?.id == "card_1")
    await store.send(.catchUpCardDismissed(sessionID: "asking", .markRead))
    await store.finish()
    #expect(updates.value.isEmpty, "Nobody's answer: the card is not taken down")
    #expect(store.state.catchUp?.handled.last?.disposition == .keepUnread)
    #expect(store.state.catchUpSessions.map(\.id) == ["asking"], "it waits for the person's answer")
  }

  @Test
  func doneTakesTheCardDownAndUndoPutsItBack() async {
    let showing = session("showing", updated: 10, forYou: card("card_1", session: "showing"))
    let updates = LockIsolated<[Update]>([])
    let store = store(home(listing: [showing]), updates: updates)

    await store.send(.catchUpTapped)
    #expect(store.state.catchUpCardKind == .shows)
    await store.send(.catchUpCardDismissed(sessionID: "showing", .markRead))
    await store.finish()
    #expect(updates.value.map(\.cardID) == ["card_1"])
    #expect(updates.value.first?.restored == nil)
    #expect(store.state.catchUp?.handled.last?.disposition == .markRead)

    await store.send(.catchUpUndoTapped)
    await store.finish()
    #expect(updates.value.count == 2)
    #expect(updates.value.last?.cardID == "card_1")
    #expect(updates.value.last?.restored?.id == "card_1")
    #expect(store.state.sessionDetail?.shownForYou?.id == "card_1", "the card stands again")
  }

  @Test
  func anAnsweredCardCannotBeUndone() async {
    let showing = session("showing", updated: 10, forYou: card("card_1", session: "showing"))
    let store = store(home(listing: [showing]))
    await store.send(.catchUpTapped)
    await store.send(.catchUpCardDismissed(sessionID: "showing", .answered))
    #expect(store.state.catchUp?.canUndo == false)
    await store.send(.catchUpUndoTapped)
    #expect(store.state.catchUp?.queue.isEmpty == true, "the answer stands")
    await store.finish()
  }

  @Test
  func aNewCardReplacesTheOpenOneInPlace() async {
    let first = card("card_1", session: "showing", title: "First")
    let second = card("card_2", session: "showing", title: "Second")
    let store = store(home(listing: [session("showing", updated: 10, forYou: first)]))
    await store.send(.catchUpTapped)
    #expect(store.state.sessionDetail?.shownForYou?.id == "card_1")

    await store.send(.serverEvent(.forYouChanged(sessionID: "showing", card: second)))
    #expect(store.state.sessions.first { $0.id == "showing" }?.forYou?.id == "card_2")
    #expect(store.state.sessionDetail?.shownForYou?.id == "card_2")
    await store.finish()
  }

  @Test
  func aHandledCardComesBackOnlyWhenItsIDIsNew() async {
    let first = card("card_1", session: "showing")
    let store = store(home(listing: [
      session("showing", updated: 10, forYou: first),
      session("other", updated: 5, forYou: card("card_9", session: "other")),
    ]))
    await store.send(.catchUpTapped)
    await store.send(.catchUpCardDismissed(sessionID: "showing", .markRead))
    await store.finish()
    #expect(store.state.catchUp?.queue == ["other"])

    // The same card is not news…
    var sessions = store.state.sessions
    if let index = sessions.firstIndex(where: { $0.id == "showing" }) { sessions[index].forYou = first }
    await store.send(.snapshotRefreshed(.init(projects: [], sessions: sessions, activeSessionIDs: [])))
    #expect(store.state.catchUp?.queue == ["other"])

    // …another one is, at the back.
    if let index = sessions.firstIndex(where: { $0.id == "showing" }) {
      sessions[index].forYou = card("card_3", session: "showing")
    }
    await store.send(.snapshotRefreshed(.init(projects: [], sessions: sessions, activeSessionIDs: [])))
    #expect(store.state.catchUp?.queue == ["other", "showing"])
    await store.finish()
  }

  // MARK: The card on the session screen

  @Test
  func theCardStandsUntilARequestNeedsTheSession() {
    let asking = card("card_1", session: "ses_1", asks: true)
    var state = SessionFeature.State(
      server: server,
      session: session("ses_1", updated: 10, forYou: asking),
      cachedItems: []
    )
    state.readsOnView = false
    state.forYou = asking
    #expect(state.shownForYou?.id == "card_1")

    // A permission the session waits on comes first: it is answered in the session.
    state.requestDock.permissionRequests = [
      OpenCodePermissionRequest(id: "per_1", sessionID: "ses_1", action: "bash", resources: ["*"]),
    ]
    #expect(state.shownForYou == nil)
  }

  @Test
  func aChoiceSendsItsWordsOnceEvenOnTwoTaps() async {
    let asking = card(
      "card_1", session: "ses_1", asks: true,
      choices: [.init(label: "Ship it", detail: "Goes out today"), .init(label: "Wait", detail: nil)]
    )
    var state = SessionFeature.State(
      server: server,
      session: session("ses_1", updated: 10, forYou: asking),
      cachedItems: []
    )
    state.readsOnView = false
    state.forYou = asking
    let sessionValue = session("ses_1", updated: 10, forYou: asking)
    let sent = LockIsolated<[String]>([])
    let store = TestStore(initialState: state) { SessionFeature() } withDependencies: {
      $0.uuid = .incrementing
      $0.openCodeClient.sendPrompt = { _, _, text, _, _, _, _ in sent.withValue { $0.append(text) } }
      $0.openCodeClient.waitForIdle = OpenCodeClient.idleNow
      $0.openCodeClient.getSession = { _, _ in sessionValue }
      $0.openCodeClient.transcript = { _, _, _ in [] }
      $0.openCodeClient.familyPendingRequests = { _, _, _ in OpenCodePendingRequests(permissions: []) }
      $0.openCodeClient.pendingInputs = { _, _ in [] }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.forYouChoiceTapped(asking.choices[0]))
    #expect(store.state.answeredForYouID == "card_1")
    // The second tap is nothing: the card is answered.
    await store.send(.forYouChoiceTapped(asking.choices[1]))
    await store.finish(timeout: .seconds(2))
    #expect(sent.value == ["Ship it"])
  }
}
