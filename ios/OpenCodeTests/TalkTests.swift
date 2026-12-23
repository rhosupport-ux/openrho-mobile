import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// The composer's wave: a call when there is a voice, the one short sheet when there is none.
@MainActor
struct TalkTests {
  let server = OpenCodeServer(url: "http://localhost:4096", username: "", password: "")
  let session = OpenCodeSession(id: "ses_talk", title: "Talk", projectID: "p", directory: "/Users/kit/project", updatedAt: .distantPast)

  private func state() -> SessionFeature.State {
    let state = SessionFeature.State(server: server, session: session, cachedItems: [])
    state.$voiceModeEnabled.withLock { $0 = false }
    state.$openAIAPIKey.withLock { $0 = nil }
    return state
  }

  @Test func withNoVoiceItSaysWhatACallNeedsAndNeverCalls() async {
    let store = TestStore(initialState: state()) { SessionFeature() }
    await store.send(.talkTapped) { $0.showsTalkSetup = true }
    #expect(store.state.voice == nil)
    #expect(!store.state.voiceModeEnabled, "Voice stays off until there is something to call")
    await store.send(.binding(.set(\.showsTalkSetup, false))) { $0.showsTalkSetup = false }
    await store.send(.talkSetupClosed)
  }

  @Test func theKeyPageOpensOnceTheSheetHasGone() async {
    let store = TestStore(initialState: state()) { SessionFeature() }
    await store.send(.talkTapped) { $0.showsTalkSetup = true }
    await store.send(.talkKeyTapped) {
      $0.showsTalkSetup = false
      $0.opensVoiceSettings = true
    }
    await store.send(.talkSetupClosed) { $0.opensVoiceSettings = false }
    await store.receive(.delegate(.openVoiceSettings(.provider)))
  }

  @Test func withAKeyOneTapCallsAndTurnsVoiceOn() async {
    let state = state()
    state.$openAIAPIKey.withLock { $0 = "sk-test" }
    defer {
      state.$voiceModeEnabled.withLock { $0 = false }
      state.$openAIAPIKey.withLock { $0 = nil }
    }
    let store = TestStore(initialState: state) { SessionFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.talkTapped)
    await store.receive(\.voiceTapped)
    #expect(store.state.voiceModeEnabled)
    #expect(!store.state.showsTalkSetup)
    #expect(store.state.voice?.target.sessionID == session.id)
    await store.skipInFlightEffects()
  }

  @Test func aSecondTapNeverEndsTheCallItStarted() async {
    var state = state()
    state.voice = VoiceFeature.State(server: server, session: session)
    let store = TestStore(initialState: state) { SessionFeature() }
    await store.send(.talkTapped)
  }
}
