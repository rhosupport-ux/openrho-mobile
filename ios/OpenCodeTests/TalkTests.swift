import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// The composer's wave: a call when the computer has a voice, the one short sheet when it has none.
@MainActor
@Suite(.serialized)
struct TalkTests {
  let server = OpenCodeServer(url: "http://talk.example:4096", username: "", password: "")
  let session = OpenCodeSession(id: "ses_talk", title: "Talk", projectID: "p", directory: "/Users/kit/project", updatedAt: .distantPast)

  private func state(_ answer: ServerVoiceModelsAnswer?) -> SessionFeature.State {
    let state = SessionFeature.State(server: server, session: session, cachedItems: [])
    state.$voiceModeEnabled.withLock { $0 = false }
    state.$openAIAPIKey.withLock { $0 = nil }
    state.$voiceModelsByServer.withLock { $0[server.persistenceID] = answer }
    return state
  }

  /// A computer that knows the voice but holds no key for it.
  private let withoutKey = ServerVoiceModelsAnswer.listed([ServerVoiceModel(model: "gpt-live-1", provider: "openai", available: false)])

  @Test func aComputerWithoutAKeyGetsTheSheetAndNeverACall() async {
    let store = TestStore(initialState: state(withoutKey)) { SessionFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.talkTapped(.composer)) { $0.talkNeed = .key }
    #expect(store.state.voice == nil)
    #expect(!store.state.voiceModeEnabled, "Voice stays off until there is something to call")
    await store.send(\.binding.talkNeed, nil) { $0.talkNeed = nil }
    await store.send(.talkSetupClosed)
  }

  @Test func theWaveStaysAwayWhileNothingCouldAnswer() {
    #expect(!state(withoutKey).offersTalk)
    #expect(state(nil).offersTalk, "A computer that has not said yet is asked at the first tap")
    withDependencies { $0.freeTalk.isOffered = { true } } operation: {
      #expect(state(withoutKey).offersTalk)
    }
  }

  @Test func aComputerThatHasNotSaidIsAskedOnceFirst() async {
    let asked = LockIsolated(0)
    let answer = AsyncStream<Void>.makeStream()
    let store = TestStore(initialState: state(nil)) { SessionFeature() } withDependencies: {
      $0.serverVoice.models = { [withoutKey] _ in
        asked.withValue { $0 += 1 }
        for await _ in answer.stream { break }
        return withoutKey.models
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.talkTapped(.composer)) { $0.isCheckingTalk = true }
    await store.send(.talkTapped(.composer))
    answer.continuation.yield()
    await store.receive(\.talkChecked) {
      $0.isCheckingTalk = false
      $0.talkNeed = .key
    }
    #expect(asked.value == 1)
    #expect(store.state.voice == nil)
  }

  @Test(arguments: [
    ServerVoiceModelsAnswer.listed([ServerVoiceModel(model: "gpt-live-1", provider: "openai", available: true)]),
    // No answer is not a missing key: the call finds out, and its own card explains.
    .noAnswer,
  ])
  func aComputerThatWasAskedThenGetsTheCall(_ answer: ServerVoiceModelsAnswer) async {
    let state = state(nil)
    defer { state.$voiceModeEnabled.withLock { $0 = false } }
    let store = TestStore(initialState: state) { SessionFeature() } withDependencies: {
      $0.serverVoice.models = { _ in answer == .noAnswer ? nil : answer.models }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.talkTapped(.composer)) { $0.isCheckingTalk = true }
    await store.receive(\.talkChecked) { $0.isCheckingTalk = false }
    await store.receive(\.voiceTapped)
    #expect(store.state.talkNeed == nil)
    #expect(store.state.voice?.target.sessionID == session.id)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func wordsWrittenWhileItAsksKeepTheCallAway() async {
    var state = state(nil)
    state.isCheckingTalk = true
    state.draft = "Never mind"
    let store = TestStore(initialState: state) { SessionFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.talkChecked(serverID: server.persistenceID, epoch: VoiceModelsCache.epoch(of: server.persistenceID), .noAnswer))
    #expect(!store.state.isCheckingTalk)
    #expect(store.state.voice == nil)
    #expect(store.state.talkNeed == nil)
  }

  @Test func theButtonWaitsUntilTheSheetHasGone() async {
    let store = TestStore(initialState: state(withoutKey)) { SessionFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.talkTapped(.composer))
    await store.send(.talkSetupTapped) {
      $0.talkNeed = nil
      $0.continuesTalkSetup = true
    }
    await store.send(.talkSetupClosed) { $0.continuesTalkSetup = false }
    await store.receive(.delegate(.openVoiceSettings(.account)))
    await store.skipInFlightEffects(strict: false)
  }

  @Test func withAKeyOneTapCallsAndTurnsVoiceOn() async {
    let state = state(withoutKey)
    state.$openAIAPIKey.withLock { $0 = "sk-test" }
    defer {
      state.$voiceModeEnabled.withLock { $0 = false }
      state.$openAIAPIKey.withLock { $0 = nil }
    }
    let store = TestStore(initialState: state) { SessionFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.talkTapped(.composer))
    await store.receive(\.voiceTapped)
    #expect(store.state.voiceModeEnabled)
    #expect(store.state.talkNeed == nil)
    #expect(store.state.voice?.target.sessionID == session.id)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func aSecondTapNeverEndsTheCallItStarted() async {
    var state = state(withoutKey)
    state.voice = VoiceFeature.State(server: server, session: session)
    let store = TestStore(initialState: state) { SessionFeature() }
    await store.send(.talkTapped(.composer))
  }
}
