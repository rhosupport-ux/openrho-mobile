// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Settings › Experimental › All Experiments (p217).
@MainActor
struct AllExperimentsTests {
  private let server = OpenCodeServer(url: "https://example.test", username: "", password: "")

  private func withDefaults(_ name: String, _ body: (UserDefaults) async -> Void) async {
    let suite = "all-experiments-\(name)-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    await withDependencies { $0.defaultAppStorage = defaults } operation: { await body(defaults) }
  }

  private func store(_ log: LockIsolated<[String]>) -> TestStoreOf<HomeSettingsFeature> {
    let store = TestStore(initialState: HomeSettingsFeature.State(server: server, isSidebarShown: Shared(value: false))) {
      HomeSettingsFeature()
    } withDependencies: {
      $0.soundEffects = .recording(log)
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  private func settle(_ store: TestStoreOf<HomeSettingsFeature>) async {
    await store.finish()
    await store.skipReceivedActions(strict: false)
  }

  private func on(_ feature: ExperimentalFeature) -> Bool { Shared(.experimental(feature)).wrappedValue }

  /// On turns on every experiment in the pane, except the ones that ask for
  /// a permission or share data, and runs what each switch does.
  @Test func onTurnsOnEveryExperimentThatJoinsAll() async {
    await withDefaults("on") { defaults in
      defaults.set(true, forKey: "experimental-all-skip-inbox-sidebar")
      let log = LockIsolated<[String]>([])
      let store = store(log)
      await store.send(.allExperimentsChanged(true))
      await settle(store)
      for feature in ExperimentalGroup.allCases.flatMap(\.features) {
        let expected = ![ExperimentalFeature.backgroundCallIntent, .shareScreenWithAgents, .inboxSidebar].contains(feature)
        #expect(on(feature) == expected, "\(feature)")
      }
      #expect(!ExperimentalFeature.agentSelection.joinsAll && !ExperimentalFeature.soundEffects.joinsAll, "off the page")
      #expect(!ExperimentalFeature.backgroundCallIntent.joinsAll)
      #expect(!ExperimentalFeature.shareScreenWithAgents.joinsAll)
      #expect(log.value.isEmpty, "Sound Effects isn’t All’s to turn on")
      #expect(Shared(.allExperiments).wrappedValue)
    }
  }

  /// While it's on, one experiment can still be switched off, and stays off
  /// the next time All turns on.
  @Test func aSwitchTurnedOffWhileAllIsOnIsSkipped() async {
    await withDefaults("skip") { defaults in
      let store = store(LockIsolated([]))
      await store.send(.allExperimentsChanged(true))
      await settle(store)
      await store.send(.experimentalFeatureChanged(.inboxSidebar, false))
      #expect(!on(.inboxSidebar))
      #expect(defaults.bool(forKey: "experimental-all-skip-inbox-sidebar"))
      await store.send(.allExperimentsChanged(false))
      await store.send(.allExperimentsChanged(true))
      await settle(store)
      #expect(!on(.inboxSidebar), "skipped stays off")
      #expect(on(.sessionLiveActivity))
      await store.send(.experimentalFeatureChanged(.inboxSidebar, true))
      #expect(!defaults.bool(forKey: "experimental-all-skip-inbox-sidebar"), "switching it back on unskips it")
      await settle(store)
    }
  }

  /// Off puts back each switch as it was before, and runs what the
  /// switches that change do.
  @Test func offRestoresEachEarlierSwitch() async {
    await withDefaults("off") { defaults in
      defaults.set(true, forKey: "experimental-share-sheet-dictation")
      defaults.set(true, forKey: "experimental-inbox-sidebar")
      defaults.set(true, forKey: "experimental-background-call-intent")
      let log = LockIsolated<[String]>([])
      let store = store(log)
      await store.send(.allExperimentsChanged(true))
      await settle(store)
      await store.send(.experimentalFeatureChanged(.inboxSidebar, false))
      await store.send(.allExperimentsChanged(false))
      await settle(store)
      for feature in ExperimentalGroup.allCases.flatMap(\.features) {
        let expected = [ExperimentalFeature.shareSheetDictation, .inboxSidebar, .backgroundCallIntent].contains(feature)
        #expect(on(feature) == expected, "\(feature)")
      }
      #expect(defaults.object(forKey: "experimental-all-saved-share-sheet-dictation") == nil, "nothing saved while it's off")
      #expect(defaults.bool(forKey: "experimental-all-skip-inbox-sidebar"), "the skip is kept for next time")
    }
  }

  /// An experiment that arrives while All is on (nothing saved for it)
  /// starts on at launch, unless it was skipped, and goes back off with All.
  @Test func aNewExperimentStartsOnWhileAllIsOn() async {
    await withDefaults("new") { defaults in
      defaults.set(true, forKey: "experimental-all")
      for feature in ExperimentalFeature.joiningAll where feature != .inAppBrowser && feature != .inboxSidebar {
        defaults.set(true, forKey: "experimental-\(feature.rawValue)")
        defaults.set(false, forKey: "experimental-all-saved-\(feature.rawValue)")
      }
      defaults.set(true, forKey: "experimental-all-skip-inbox-sidebar")
      ExperimentalFeature.adoptNewExperimentsIntoAll()
      #expect(on(.inAppBrowser))
      #expect(!on(.inboxSidebar), "skipped before, still off")
      #expect(defaults.object(forKey: "experimental-all-saved-in-app-browser") as? Bool == false)
      ExperimentalFeature.adoptNewExperimentsIntoAll()
      #expect(on(.inAppBrowser))

      let store = store(LockIsolated([]))
      await store.send(.allExperimentsChanged(false))
      await settle(store)
      #expect(!on(.inAppBrowser))
    }
  }

  /// Sound Effects, on its own page, isn't part of All: switching All on or off, and
  /// launch while it's on, leave it as the person set it.
  @Test(arguments: [false, true])
  func allLeavesSoundEffectsAlone(soundOn: Bool) async {
    await withDefaults("sound-\(soundOn)") { defaults in
      defaults.set(soundOn, forKey: "experimental-sound-effects")
      let store = store(LockIsolated([]))
      await store.send(.allExperimentsChanged(true))
      await settle(store)
      #expect(on(.soundEffects) == soundOn)
      #expect(on(.shareSheetDictation), "what is on the page still joins")
      ExperimentalFeature.adoptNewExperimentsIntoAll()
      #expect(on(.soundEffects) == soundOn)
      #expect(defaults.object(forKey: "experimental-all-saved-sound-effects") == nil, "nothing saved for it")
      await store.send(.experimentalFeatureChanged(.soundEffects, !soundOn))
      #expect(defaults.object(forKey: "experimental-all-skip-sound-effects") == nil, "flipping it isn't a skip")
      await store.send(.allExperimentsChanged(false))
      await settle(store)
      #expect(on(.soundEffects) == !soundOn, "All turning off keeps the person's choice")
    }
  }

  /// With All off, launch changes nothing.
  @Test func launchLeavesSwitchesAloneWhileAllIsOff() async {
    await withDefaults("launch-off") { defaults in
      ExperimentalFeature.adoptNewExperimentsIntoAll()
      #expect(ExperimentalFeature.allCases.allSatisfy { !on($0) })
      #expect(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("experimental-all-saved-") })
    }
  }

  /// All switching Session Live Activity off ends the activity, as the
  /// switch itself does.
  @Test func allSwitchingTheLiveActivityOffEndsIt() async {
    var state = HomeFeature.State(server: server, snapshot: .init(projects: [], sessions: [], activeSessionIDs: []))
    state.sessionActivity = SessionLiveActivity.Tracked(
      attributes: SessionActivityAttributes(serverKey: "s", sessionID: "ses_1"),
      content: .init(title: "Run", phase: .working, startedAt: Date(timeIntervalSince1970: 0))
    )
    let pushes = LockIsolated<[SessionActivityAttributes.ContentState?]>([])
    let store = TestStore(initialState: state) { HomeFeature() } withDependencies: {
      $0.sessionLiveActivity.update = { content, _ in pushes.withValue { $0.append(content) } }
    }
    await store.send(.settings(.experimentalFeatureApplied(.sessionLiveActivity, false))) {
      $0.sessionActivity = nil
    }
    await store.finish()
    #expect(pushes.value == [nil])
  }
}
