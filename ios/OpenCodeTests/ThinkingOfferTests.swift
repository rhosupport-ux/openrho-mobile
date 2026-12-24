import ComposableArchitecture
import Foundation
import Synchronization
import Testing
@testable import OpenCode

/// Answer Now, Think Less and Keep Going under a long thought.
@MainActor
struct ThinkingOfferTests {
  private let start = Date(timeIntervalSince1970: 1_000)

  private func state(_ variant: String? = nil) -> SessionFeature.State {
    var session = OpenCodeSession(id: "ses_1", title: "T", projectID: "prj", directory: "/w", updatedAt: start)
    session.model = OpenCodeModelRef(id: "m", providerID: "p", variant: variant)
    var state = SessionFeature.State(
      server: OpenCodeServer(url: "http://localhost:4096", username: "opencode", password: "a"), session: session,
      cachedItems: [.userText(id: "msg_u", text: "Go")], isRunning: true
    )
    state.models = [OpenCodeModel(modelID: "m", providerID: "p", name: "M", variants: ["low", "medium", "high"], defaultVariant: "medium")]
    return state
  }

  private func store(
    _ clock: TestClock<Duration>, takes: Bool = true,
    ask: @escaping @Sendable (OpenCodeThinkingAsk) throws(OpenCodeClientError) -> Void = { _ in }
  ) -> TestStoreOf<SessionFeature> {
    let store = TestStore(initialState: state()) { SessionFeature() } withDependencies: {
      $0.continuousClock = clock
      $0.date = .constant(start)
      $0.uuid = .incrementing
      $0.openCodeClient.takesThinkingAsks = { _ in takes }
      $0.openCodeClient.askThinking = { _, _, which throws(OpenCodeClientError) in try ask(which); return true }
    }
    store.exhaustivity = .off
    return store
  }

  private func think(_ ordinal: Int) -> SessionFeature.Action {
    .contentBatch(sessionID: "ses_1", events: [.reasoningStarted(messageID: "msg_a", ordinal: ordinal)])
  }

  @Test func aThoughtIsAskedAboutOnceItHasGoneOnForThreeMinutes() async {
    let clock = TestClock()
    let store = store(clock)
    await store.send(think(0))
    await clock.advance(by: .seconds(179))
    #expect(store.state.openThinkingOffer == nil)
    await store.send(.contentBatch(sessionID: "ses_1", events: [.reasoningDelta(messageID: "msg_a", ordinal: 0, delta: "Hm.")]))
    await clock.advance(by: .seconds(1))
    await store.receive(.thinkingRanLong(thoughtID: "msg_a-reasoning-0"))
    #expect(store.state.openThinkingOffer == ThinkingOffer(thoughtID: "msg_a-reasoning-0", canThinkLess: true))

    await store.send(.thinkingAskTapped(thoughtID: "msg_a-reasoning-0", nil))
    #expect(store.state.openThinkingOffer == nil, "Keep Going is an answer")
    await store.send(.thinkingRanLong(thoughtID: "msg_a-reasoning-0"))
    #expect(store.state.openThinkingOffer == nil)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func aThoughtThatEndsInTimeIsNeverAskedAbout() async {
    let clock = TestClock()
    let store = store(clock)
    await store.send(think(0))
    await clock.advance(by: .seconds(100))
    await store.send(think(1))
    await clock.advance(by: .seconds(100))
    #expect(store.state.thinkingOffer == nil, "each thought has its own three minutes")
    await store.send(.contentBatch(sessionID: "ses_1", events: [.textStarted(messageID: "msg_a", ordinal: 0)]))
    await clock.advance(by: .seconds(400))
    #expect(store.state.thinkingOffer == nil)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func anOlderOpenRhoIsNotAskedForItWouldJustStop() async {
    let clock = TestClock()
    let store = store(clock, takes: false)
    await store.send(think(0))
    await clock.advance(by: .seconds(400))
    #expect(store.state.thinkingOffer == nil)
    #expect(OpenCodeThinkingAsk.isTaken(by: "2.6.0") && OpenCodeThinkingAsk.isTaken(by: "2.10.1") && OpenCodeThinkingAsk.isTaken(by: "3.0.0"))
    for version in ["2.5.3", "1.9.0", "2.6", "dev", nil] { #expect(!OpenCodeThinkingAsk.isTaken(by: version)) }
    await store.skipInFlightEffects(strict: false)
  }

  @Test func theLowestLevelOffersNoLess() {
    #expect(!state("low").canThinkLess)
    #expect(state("high").canThinkLess)
    #expect(state("default").canThinkLess && state().canThinkLess, "the model's own level is medium")
    var unknown = state()
    unknown.models = []
    #expect(!unknown.canThinkLess)
  }

  @Test func anAskGoesOutOnceAndComesBackWhenItFails() async {
    let clock = TestClock()
    let asked = Mutex<[OpenCodeThinkingAsk]>([])
    let store = store(clock)
    // The answer waits until both taps are made.
    let answer = AsyncStream<Void>.makeStream()
    store.dependencies.openCodeClient.askThinking = { _, _, which throws(OpenCodeClientError) in
      asked.withLock { $0.append(which) }
      for await _ in answer.stream {}
      throw OpenCodeClientError(message: "Down.", statusCode: 503)
    }
    await store.send(think(0))
    await clock.advance(by: .seconds(180))
    await store.receive(.thinkingRanLong(thoughtID: "msg_a-reasoning-0"))
    await store.send(.thinkingAskTapped(thoughtID: "msg_a-reasoning-0", .answer))
    await store.send(.thinkingAskTapped(thoughtID: "msg_a-reasoning-0", .answer))
    answer.continuation.finish()
    await store.receive(.thinkingAskFailed(sessionID: "ses_1", thoughtID: "msg_a-reasoning-0"))
    #expect(asked.withLock { $0 } == [.answer])
    #expect(store.state.openThinkingOffer != nil, "offered again")
    guard case let .info(_, text)? = store.state.items.last else { Issue.record("nothing said"); return }
    #expect(text == "Couldn’t reach the model. It goes on thinking.")
    await store.skipInFlightEffects(strict: false)
  }
}
