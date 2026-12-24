// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
struct HomeChildFeatureTests {
  private let server = OpenCodeServer(url: "https://home.example", username: "", password: "")

  /// Automatic also asks the connected server's voice models, so a call
  /// knows before it starts whether the server or this iPhone takes it.
  @Test func settingsChecksSupportForItsScopedServer() async {
    @Shared(.serverVoiceSupportByServer) var support: [String: ServerVoiceSupport]
    @Shared(.voiceModelsByServer) var models: [String: ServerVoiceModelsAnswer]
    defer {
      $support.withLock { $0 = [:] }
      $models.withLock { $0 = [:] }
    }
    let server = server
    let gptLive = ServerVoiceModel(model: "gpt-live-1", provider: "openai", available: true)
    let store = TestStore(initialState: HomeSettingsFeature.State(server: server)) {
      HomeSettingsFeature()
    } withDependencies: {
      $0.serverVoice.models = { requested in
        #expect(requested == server)
        return [gptLive]
      }
      $0.serverVoice.checkSupport = { requested in
        #expect(requested == server)
        return .supported
      }
    }
    await store.send(.checkServerVoiceSupport)
    await store.receive(.voiceModelsLoaded(serverID: server.persistenceID, asked: 0, .listed([gptLive])))
    await store.receive(.serverVoiceSupportLoaded(serverID: server.persistenceID, .supported))
    #expect(support[server.persistenceID] == .supported)
    #expect(models[server.persistenceID] == .listed([gptLive]))
    await store.finish()
  }

  @Test func notificationsSettingsReadsThePermissionAndTheChoice() async {
    let saved = PushSetting(isOn: false, off: [.finished])
    let store = TestStore(initialState: HomeNotificationsFeature.State(server: server)) {
      HomeNotificationsFeature()
    } withDependencies: {
      $0.notificationPermission.status = { .enabled }
      $0.sessionNotifications.setting = { _ in saved }
    }
    await store.send(.notificationSettingsRequested)
    await store.receive(.pushSettingLoaded(saved)) {
      $0.status.setting = saved
    }
    await store.receive(.notificationPermissionLoaded(.enabled)) {
      $0.status.notificationPermission = .enabled
    }
    await store.finish()
  }

  @Test func withoutARelayThePageReadsNothing() async {
    let store = TestStore(initialState: HomeNotificationsFeature.State(server: server)) {
      HomeNotificationsFeature()
    } withDependencies: {
      $0.sessionNotifications.isAvailable = false
      $0.notificationPermission.status = {
        Issue.record("A build with no relay must not read the permission")
        return .notDetermined
      }
      $0.sessionNotifications.isOffered = { _ in
        Issue.record("A build with no relay must not ask the computer")
        return nil
      }
    }
    await store.send(.notificationSettingsRequested)
    await store.send(.notificationOfferRequested)
    await store.finish()
  }

  @Test func turningOnAsksForPermissionWhenNeverAskedThenSavesTheChoice() async {
    var state = HomeNotificationsFeature.State(server: server)
    state.status.notificationPermission = .notDetermined
    state.status.setting = PushSetting(isOn: false)
    let wanted = PushSetting(isOn: true)
    let told = LockIsolated<[PushSetting]>([])
    let store = TestStore(initialState: state) { HomeNotificationsFeature() } withDependencies: {
      $0.notificationPermission.status = { .notDetermined }
      $0.notificationPermission.request = { .enabled }
      $0.sessionNotifications.setSetting = { requested, setting in
        #expect(requested == server)
        told.withValue { $0.append(setting) }
        return .told
      }
    }
    await store.send(.notificationsToggled(true)) {
      $0.status.setting = wanted
      $0.status.isChanging = true
    }
    await store.receive(.notificationsChanged(.enabled, wanted, nil)) {
      $0.status.notificationPermission = .enabled
      $0.status.setting = wanted
      $0.status.isChanging = false
    }
    await store.finish()
    #expect(told.value == [wanted])
  }

  @Test func turningOnWithoutPermissionKeepsItOffAndAsksNothing() async {
    var state = HomeNotificationsFeature.State(server: server)
    state.status.notificationPermission = .disabled
    state.status.setting = PushSetting(isOn: false)
    let store = TestStore(initialState: state) { HomeNotificationsFeature() } withDependencies: {
      $0.notificationPermission.status = { .disabled }
      $0.notificationPermission.request = {
        Issue.record("Denied permission must use Settings, not ask again")
        return .disabled
      }
      $0.sessionNotifications.setSetting = { _, _ in
        Issue.record("Nothing is told while the permission is off")
        return .told
      }
    }
    await store.send(.notificationsToggled(true)) {
      $0.status.setting = PushSetting(isOn: true)
      $0.status.isChanging = true
    }
    await store.receive(.notificationsChanged(.disabled, PushSetting(isOn: false), nil)) {
      $0.status.setting = PushSetting(isOn: false)
      $0.status.isChanging = false
    }
    await store.finish()
  }

  @Test(arguments: [
    (PushTold.failed, "Couldn’t change notifications. Try again."), (.tooOld, "Your computer needs a newer OpenRho."),
  ])
  func aRefusedChangeKeepsTheChoiceAndSaysWhy(_ answer: PushTold, _ words: String) async {
    var state = HomeNotificationsFeature.State(server: server)
    state.status.notificationPermission = .enabled
    state.status.setting = PushSetting(isOn: true)
    let store = TestStore(initialState: state) { HomeNotificationsFeature() } withDependencies: {
      $0.notificationPermission.status = { .enabled }
      $0.sessionNotifications.setSetting = { _, _ in answer }
    }
    await store.send(.notificationKindToggled(.finished, false)) {
      $0.status.setting = PushSetting(isOn: true, off: [.finished])
      $0.status.isChanging = true
    }
    await store.receive(.notificationsChanged(
      .enabled, PushSetting(isOn: true), words
    )) {
      $0.status.setting = PushSetting(isOn: true)
      $0.status.isChanging = false
      $0.status.error = words
    }
    await store.finish()
  }

  @Test func pickingWhatToBeNotifiedAboutSavesIt() async {
    var state = HomeNotificationsFeature.State(server: server)
    state.status.notificationPermission = .enabled
    state.status.setting = PushSetting(isOn: true)
    let wanted = PushSetting(isOn: true, off: [.finished])
    let store = TestStore(initialState: state) { HomeNotificationsFeature() } withDependencies: {
      $0.notificationPermission.status = { .enabled }
      $0.sessionNotifications.setSetting = { _, setting in setting == wanted ? .told : .failed }
    }
    await store.send(.notificationKindToggled(.finished, false)) {
      $0.status.setting = wanted
      $0.status.isChanging = true
    }
    await store.receive(.notificationsChanged(.enabled, wanted, nil)) {
      $0.status.setting = wanted
      $0.status.isChanging = false
    }
    await store.finish()
  }

  @Test(arguments: [true, false, Bool?.none])
  func theComputerIsAskedWhetherItSendsNotifications(_ isOffered: Bool?) async {
    let store = TestStore(initialState: HomeNotificationsFeature.State(server: server)) {
      HomeNotificationsFeature()
    } withDependencies: {
      $0.sessionNotifications.isOffered = { requested in
        #expect(requested == server)
        return isOffered
      }
    }
    await store.send(.notificationOfferRequested)
    // No answer leaves what was known, which is nothing yet.
    let isKnown: ((inout HomeNotificationsFeature.State) throws -> Void)? = isOffered.map { answer in { $0.status.isOffered = answer } }
    await store.receive(.notificationOfferLoaded(isOffered), assert: isKnown)
    await store.finish()
  }

  @Test func connectionRetriesReplaceThePreviousTimerWithoutDisconnecting() async {
    let clock = TestClock()
    var state = HomeConnectionFeature.State(server: server)
    state.isEventStreamLive = true
    let store = TestStore(initialState: state) { HomeConnectionFeature() } withDependencies: {
      $0.continuousClock = clock
    }
    await store.send(.snapshotFailed) { $0.snapshotFailures = 1 }
    await store.send(.snapshotFailed) { $0.snapshotFailures = 2 }
    await clock.advance(by: .seconds(1))
    await clock.advance(by: .seconds(1))
    await store.receive(.snapshotRetryRequested)
    await store.finish()
    #expect(store.state.isConnected)
    #expect(store.state.isEventStreamLive)
  }

  @Test func connectionLossKeepsOneLastKnownDeadlineAcrossRepeatedFailures() async {
    let clock = TestClock()
    let now = Date(timeIntervalSince1970: 100)
    var state = HomeConnectionFeature.State(server: server)
    state.isEventStreamLive = true
    let store = TestStore(initialState: state) { HomeConnectionFeature() } withDependencies: {
      $0.continuousClock = clock
      $0.homeSnapshotDate = .constant(now)
    }
    await store.send(.connectionLost) {
      $0.connectionStatus = .reconnecting
      $0.isEventStreamLive = false
      $0.lastKnownActivityDeadline = now.addingTimeInterval(HomeFeature.lastKnownActivityLifetime)
      $0.isRecovering = true
    }
    // A second failure inside the grace stays Reconnecting.
    await store.send(.connectionLost)
    await clock.advance(by: .seconds(2.5))
    await store.receive(.reconnectingGraceElapsed) { $0.showsRecovery = true }
    await clock.advance(by: .seconds(2.5))
    await store.receive(.offlineGraceElapsed(pathDown: false)) {
      $0.connectionStatus = .disconnected
      $0.isRecovering = false
      $0.showsRecovery = false
    }
    await clock.advance(by: .seconds(HomeFeature.lastKnownActivityLifetime - 5))
    await store.receive(.lastKnownActivityExpired) { $0.lastKnownActivityDeadline = nil }
    await store.finish()
  }

  @Test func backgroundingAnOutageCancelsTheChildStream() async {
    let clock = TestClock()
    let subscriptions = LockIsolated(0)
    var state = HomeConnectionFeature.State(server: server)
    state.isStreaming = true
    state.connectionStatus = .disconnected
    let store = TestStore(initialState: state) { HomeConnectionFeature() } withDependencies: {
      $0.continuousClock = clock
      $0.openCodeClient.events = { _ in
        subscriptions.withValue { $0 += 1 }
        return AsyncThrowingStream { $0.finish(throwing: URLError(.cannotConnectToHost)) }
      }
      $0.backgroundTime.hold = { _, _ in Issue.record("An outage must not hold background time") }
    }
    await store.send(.networkRerouted)
    await store.receive(.connectionLost)
    await store.send(.sceneEnteredBackground) { $0.isInBackground = true }
    await clock.advance(by: .seconds(120))
    await store.finish()
    #expect(subscriptions.value == 1)
  }

  @Test func rejectedCredentialsDoNotRestartTheChildStream() async {
    var state = HomeConnectionFeature.State(server: server)
    state.isStreaming = true
    state.isEventStreamLive = true
    let store = TestStore(initialState: state) { HomeConnectionFeature() }
    await store.send(.eventStreamFailed(.init(message: "Sign-in failed", statusCode: 401))) {
      $0.connectionErrorMessage = "Sign-in failed"
      $0.credentialsRejected = true
      $0.connectionStatus = .disconnected
      $0.isEventStreamLive = false
    }
    await store.send(.networkRerouted)
    await store.send(.retryConnectionTapped)
    await store.finish()
  }

  /// Only a 401 is a credential problem; any other failure leaves Try Again
  /// working, and a later 401 still stops the stream.
  @Test func otherStreamFailuresStillRetry() async {
    var state = HomeConnectionFeature.State(server: server)
    state.isStreaming = true
    state.isEventStreamLive = true
    let subscriptions = LockIsolated(0)
    let rejected = OpenCodeClientError(message: "Sign-in failed", statusCode: 401)
    let store = TestStore(initialState: state) { HomeConnectionFeature() } withDependencies: {
      $0.continuousClock = TestClock()
      $0.openCodeClient.events = { _ in
        subscriptions.withValue { $0 += 1 }
        return AsyncThrowingStream {
          $0.yield(.connected)
          $0.finish(throwing: rejected)
        }
      }
    }
    await store.send(.eventStreamFailed(.init(message: "The server had a problem", statusCode: 500))) {
      $0.connectionErrorMessage = "The server had a problem"
      $0.connectionStatus = .disconnected
      $0.isEventStreamLive = false
    }
    // Try Again shows Reconnecting at once: the person asked.
    await store.send(.retryConnectionTapped) {
      $0.connectionStatus = .reconnecting
      $0.showsRecovery = true
      $0.isRecovering = true
    }
    await store.receive(.serverConnected(server)) {
      $0.connectionErrorMessage = nil
      $0.hasConnected = true
      $0.isEventStreamLive = true
      $0.showsRecovery = false
      $0.isRecovering = false
    }
    await store.receive(.eventStreamFailed(rejected)) {
      $0.connectionErrorMessage = "Sign-in failed"
      $0.credentialsRejected = true
      $0.connectionStatus = .disconnected
      $0.isEventStreamLive = false
    }
    await store.send(.retryConnectionTapped)
    await store.finish()
    #expect(subscriptions.value == 1)
  }

  @Test func reconnectingClearsRejectedCredentials() async {
    var state = HomeConnectionFeature.State(server: server)
    state.connectionStatus = .disconnected
    state.connectionErrorMessage = "Sign-in failed"
    state.credentialsRejected = true
    let store = TestStore(initialState: state) { HomeConnectionFeature() }
    await store.send(.serverConnected(server)) {
      $0.connectionStatus = .reconnecting
      $0.connectionErrorMessage = nil
      $0.credentialsRejected = false
      $0.hasConnected = true
      $0.isEventStreamLive = true
    }
  }

  @Test func overflowResubscribesAndEmitsConnectedAgain() async {
    let clock = TestClock()
    let subscriptions = LockIsolated(0)
    let second = AsyncThrowingStream<OpenCodeServerEvent, any Error>.makeStream()
    let now = Date(timeIntervalSince1970: 100)
    var state = HomeConnectionFeature.State(server: server)
    state.isStreaming = true
    let store = TestStore(initialState: state) { HomeConnectionFeature() } withDependencies: {
      $0.continuousClock = clock
      $0.homeSnapshotDate = .constant(now)
      $0.openCodeClient.events = { _ in
        if subscriptions.withValue({ $0 += 1; return $0 }) > 1 { return second.stream }
        let first = AsyncThrowingStream<OpenCodeServerEvent, any Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        first.continuation.yieldRecoverably(.connected)
        first.continuation.yieldRecoverably(.connected)
        return first.stream
      }
    }
    await store.send(.networkRerouted)
    await store.receive(.serverConnected(server)) {
      $0.hasConnected = true
      $0.isEventStreamLive = true
    }
    await store.receive(.connectionLost) {
      $0.connectionStatus = .reconnecting
      $0.isEventStreamLive = false
      $0.lastKnownActivityDeadline = now.addingTimeInterval(HomeFeature.lastKnownActivityLifetime)
      $0.isRecovering = true
    }
    await clock.advance(by: .seconds(1))
    second.continuation.yield(.connected)
    await store.receive(.serverConnected(server)) {
      $0.isEventStreamLive = true
      $0.isRecovering = false
    }
    #expect(subscriptions.value == 2)
    await store.send(.connectionLost) {
      $0.isEventStreamLive = false
      $0.isRecovering = true
    }
    await store.send(.sceneEnteredBackground) {
      $0.isInBackground = true
      $0.isRecovering = false
    }
    await clock.advance(by: .seconds(HomeFeature.lastKnownActivityLifetime))
    await store.receive(.lastKnownActivityExpired) { $0.lastKnownActivityDeadline = nil }
    await store.finish()
  }
}
