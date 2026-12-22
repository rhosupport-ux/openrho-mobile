import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
@Suite(.serialized)
struct RhoVoiceSettingsTests {
  private func preserve() -> () -> Void {
    let state = RhoVoiceSettingsFeature.State()
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    let oldEpoch = epoch
    let old = (state.credential, state.answer, state.entitlement, state.usage, state.pickedModel, state.pickedVoice)
    return {
      @Shared(.rhoVoiceReadinessEpoch) var epoch
      $epoch.withLock { $0 = oldEpoch }
      state.$credential.withLock { $0 = old.0 }
      state.$answer.withLock { $0 = old.1 }
      state.$entitlement.withLock { $0 = old.2 }
      state.$usage.withLock { $0 = old.3 }
      state.$pickedModel.withLock { $0 = old.4 }
      state.$pickedVoice.withLock { $0 = old.5 }
    }
  }

  @Test func gatewayEditRequiresNewCredentialsAndDropsOldCatalog() async {
    let restore = preserve(); defer { restore() }
    let state = RhoVoiceSettingsFeature.State()
    state.$credential.withLock { $0 = RhoVoiceCredential(gateway: "https://one.example", token: "one-secret") }
    state.$answer.withLock { $0 = .unsupported }
    state.$entitlement.withLock { $0 = .unknown }
    state.$pickedModel.withLock { $0 = "old-model" }
    state.$pickedVoice.withLock { $0 = "old-voice" }
    let store = TestStore(initialState: state) { RhoVoiceSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.gatewayEdited("https://two.example"))
    #expect(store.state.token == nil)
    #expect(store.state.answer == nil)
    #expect(store.state.entitlement == nil)
    #expect(store.state.pickedModel.isEmpty)
    #expect(store.state.pickedVoice.isEmpty)
    #expect(store.state.availability == .unconfigured)
    await store.finish()
  }

  @Test func supersededGenerationCannotOverwriteCurrentAnswer() async {
    let restore = preserve(); defer { restore() }
    let configuration = RhoVoiceConfiguration(gateway: "https://one.example", token: "one")!
    let state = RhoVoiceSettingsFeature.State()
    state.$credential.withLock { $0 = RhoVoiceCredential(gateway: configuration.gateway, token: configuration.token) }
    state.$answer.withLock { $0 = .unsupported }
    state.$entitlement.withLock { $0 = .unknown }
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    $epoch.withLock { $0 = 2 }
    let store = TestStore(initialState: state) { RhoVoiceSettingsFeature() }

    await store.send(.probeResponse(
      generation: 1,
      configuration: configuration,
      answer: .listed(.empty),
      entitlement: .entitled(RhoVoiceUsage(tiers: []))
    ))
    #expect(store.state.answer == .unsupported)
    #expect(store.state.entitlement == .unknown)
    await store.finish()
  }

  @Test func staleProbeCannotOverwriteAnotherOriginOrAccount() async {
    let restore = preserve(); defer { restore() }
    let first = RhoVoiceConfiguration(gateway: "https://one.example", token: "one")!
    let second = RhoVoiceConfiguration(gateway: "https://two.example", token: "two")!
    let state = RhoVoiceSettingsFeature.State()
    state.$credential.withLock { $0 = RhoVoiceCredential(gateway: second.gateway, token: second.token) }
    let store = TestStore(initialState: state) { RhoVoiceSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.probeResponse(
      generation: store.state.readinessEpoch,
      configuration: first,
      answer: .unsupported,
      entitlement: .entitled(RhoVoiceUsage(tiers: []))
    ))
    #expect(store.state.answer == nil)
    #expect(store.state.entitlement == nil)

    await store.send(.probeResponse(
      generation: store.state.readinessEpoch,
      configuration: second,
      answer: .unsupported,
      entitlement: .unknown
    ))
    #expect(store.state.answer == .unsupported)
    #expect(store.state.entitlement == .unknown)
    await store.finish()
  }

  @Test func supersededSettingsProbeNeverLeavesRefreshDisabled() async {
    let restore = preserve(); defer { restore() }
    let configuration = RhoVoiceConfiguration(gateway: "https://one.example", token: "one")!
    let state = RhoVoiceSettingsFeature.State()
    state.$credential.withLock { $0 = RhoVoiceCredential(gateway: configuration.gateway, token: configuration.token) }
    let store = TestStore(initialState: state) { RhoVoiceSettingsFeature() } withDependencies: {
      // The gateway never answers: only something newer can end a Settings probe.
      $0.rhoVoice.catalog = { _ in
        _ = try? await Task.never()
        return .unsupported
      }
      $0.rhoVoice.entitlement = { _ in .unknown }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.refreshTapped)
    let settingsGeneration = store.state.readinessEpoch
    #expect(store.state.isChecking)
    // A foreground probe shares the epoch and the cancellation ID, so this probe may never answer:
    // Settings stops showing Checking… and Refresh Catalog is enabled again at once.
    _ = RhoVoiceReadiness.begin()
    #expect(!store.state.isChecking)

    // Refresh again; a call refusal for the same account supersedes it the same way.
    await store.send(.refreshTapped)
    #expect(store.state.isChecking)
    RhoVoiceEntitlement.recordFailure(RhoVoiceError.signInRequired, configuration: configuration)
    #expect(!store.state.isChecking)

    // A superseded answer that does land publishes nothing.
    await store.send(.probeResponse(
      generation: settingsGeneration, configuration: configuration,
      answer: .listed(.empty), entitlement: .unknown
    ))
    #expect(store.state.answer == nil)
    #expect(!store.state.isChecking)
    await store.skipInFlightEffects()
  }
}
