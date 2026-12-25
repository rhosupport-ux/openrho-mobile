// OpenRho origin: new file.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

nonisolated private let server = OpenCodeServer(url: "https://saved.example", username: "kit", password: "test")
nonisolated private let session = OpenCodeSession(
  id: "ses_call", title: "Fix login", projectID: "prj_app", directory: "/work/app", updatedAt: Date(timeIntervalSince1970: 100)
)

/// The call's gear, what a change in Settings › Voice waits for, and Restart call.
@MainActor
@Suite(.serialized)
struct CallSettingsTests {
  private let started = CallSettings(
    way: .ownKey, engine: .realtime, provider: .openAI, server: .automatic, delegator: .builtIn, voice: .marin, rhoVoice: "", turns: VoiceTurns()
  )

  private func changes(_ base: CallSettings, _ change: (inout CallSettings) -> Void) -> Set<CallSetting> {
    var next = base
    change(&next)
    return next.changes(from: base)
  }

  @Test func onlyWhatTheNextCallReadsWaitsForIt() {
    #expect(changes(started) { _ in }.isEmpty)
    #expect(changes(started) { $0.voice = .cedar } == [.voice])
    #expect(changes(started) { $0.turns = VoiceTurns(mode: .simple) } == [.turns])
    #expect(changes(started) { $0.delegator = .viewedSession } == [.delegator])
    #expect(changes(started) { $0.server = .phone } == [.provider])
    #expect(changes(started) { $0.engine = .gptLive } == [.talk])
    // GPT-Live takes its own turns: the saved ones change nothing for it.
    var live = started
    live.engine = .gptLive
    #expect(changes(live) { $0.turns = VoiceTurns(mode: .simple) }.isEmpty)
    #expect(changes(live) { $0.rhoVoice = "v1" }.isEmpty)
    // RHOBEAR Omni speaks with its own voices.
    var omni = started
    omni.engine = .rhobearOmni
    #expect(changes(omni) { $0.rhoVoice = "v1" } == [.voice])
    #expect(changes(omni) { $0.voice = .cedar }.isEmpty)
  }

  @Test func aFreeCallWaitsOnlyForAnotherWayToTalk() {
    var free = started
    free.way = .free
    #expect(changes(free) { $0.voice = .cedar; $0.server = .phone }.isEmpty)
    #expect(changes(free) { $0.way = .ownKey } == [.talk])
  }

  @Test func theGearLeavesTheCallAsTheOrbAndClosingSettingsBringsItBack() async {
    var state = VoiceFeature.State(server: server, session: session)
    state.phase = .live
    state.floatingStage.stage = .full
    let store = TestStore(initialState: state) { VoiceFeature() }
    await store.send(.settingsTapped) {
      $0.stageBeforeSettings = .full
      $0.floatingStage.stage = .orb
    }
    await store.receive(.delegate(.openVoiceSettings(.voice)))
    await store.send(.settingsClosed) {
      $0.stageBeforeSettings = nil
      $0.floatingStage.stage = .full
    }
    // Settings opened any other way leaves the call alone.
    await store.send(.settingsClosed)
  }

  @Test func restartingHangsUpAndCallsAgainKeepingTheTalk() async {
    let calls = LockIsolated<[AsyncThrowingStream<VoiceCallEvent, any Error>.Continuation]>([])
    let ends = LockIsolated(0)
    let store = TestStore(initialState: VoiceFeature.State(server: server, session: session)) { VoiceFeature() } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.continuousClock = TestClock()
      $0.voiceCall.start = { _, _ in
        let (events, continuation) = AsyncThrowingStream<VoiceCallEvent, any Error>.makeStream()
        calls.withValue { $0.append(continuation) }
        return events
      }
      $0.voiceCall.end = { ends.withValue { $0 += 1 } }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    store.state.$apiKey.withLock { $0 = "sk-test" }
    let voice = store.state.callVoice
    defer { store.state.$callVoice.withLock { $0 = voice } }

    await store.send(.start)
    let before = store.state.startedSettings
    #expect(before != nil)
    while calls.value.isEmpty { await Task.yield() }
    calls.value[0].yield(.connected)
    await store.receive(\.callEvent) { $0.phase = .live }
    calls.value[0].yield(.userTranscript(itemID: "u1", text: "Fix the login page", final: true))
    await store.receive(\.callEvent)
    store.state.$callVoice.withLock { $0 = voice == .cedar ? .marin : .cedar }

    await store.send(.restartTapped) { $0.phase = .connecting }
    #expect(store.state.startedSettings == nil, "Nothing waits any more")
    await store.receive(\.restartReady)
    await store.receive(\.start)
    #expect(ends.value == 1, "The old call was hung up once")
    #expect(store.state.previousCallTail == ["user: Fix the login page"], "The new call knows what was said")
    #expect(store.state.target.sessionID == session.id)
    #expect(store.state.startedSettings != before, "The new call runs on what was saved")
    await store.skipInFlightEffects(strict: false)
  }

  /// Voice is the page Settings shows, so one Back is back at the call.
  @Test func theCallsGearOpensVoiceItself() async {
    var state = HomeFeature.State(server: server, snapshot: .init(projects: [], sessions: [session], activeSessionIDs: []))
    var detail = SessionFeature.State(server: server, session: session, cachedItems: [])
    detail.voice = VoiceFeature.State(server: server, session: session)
    detail.voice?.stageBeforeSettings = .card
    state.sessionDetail = detail
    state.showSettings(at: .voice)
    #expect(state.isSettingsShown && state.settingsForCall)
    state.sessionDetail?.voice?.stageBeforeSettings = nil
    state.showSettings(at: .voice)
    #expect(!state.settingsForCall, "A failed call's card opens Settings as before")
  }
}
