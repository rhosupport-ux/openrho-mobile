import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
@Suite(.serialized)
struct RhoVoiceReadinessTests {
  private func preserve() -> () -> Void {
    @Shared(.rhoVoiceCredential) var credential
    @Shared(.rhoVoiceCatalogAnswer) var answer
    @Shared(.rhoVoiceEntitlement) var entitlement
    @Shared(.rhoVoiceUsage) var usage
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    @Shared(.rhoVoiceModel) var model
    @Shared(.rhoVoice) var voice
    @Shared(.savedServer) var savedServer
    @Shared(.savedServers) var savedServers
    let old = (credential, answer, entitlement, usage, epoch, model, voice, savedServer, savedServers)
    return {
      @Shared(.rhoVoiceCredential) var credential
      @Shared(.rhoVoiceCatalogAnswer) var answer
      @Shared(.rhoVoiceEntitlement) var entitlement
      @Shared(.rhoVoiceUsage) var usage
      @Shared(.rhoVoiceReadinessEpoch) var epoch
      @Shared(.rhoVoiceModel) var model
      @Shared(.rhoVoice) var voice
      @Shared(.savedServer) var savedServer
      @Shared(.savedServers) var savedServers
      $credential.withLock { $0 = old.0 }
      $answer.withLock { $0 = old.1 }
      $entitlement.withLock { $0 = old.2 }
      $usage.withLock { $0 = old.3 }
      $epoch.withLock { $0 = old.4 }
      $model.withLock { $0 = old.5 }
      $voice.withLock { $0 = old.6 }
      $savedServer.withLock { $0 = old.7 }
      $savedServers.withLock { $0 = old.8 }
    }
  }

  /// The gateway page is gone: the address and token it once asked for leave
  /// the phone at launch, and nothing is asked with them.
  @Test func coldLaunchTakesTheOldGatewaySignInAway() async {
    let restore = preserve(); defer { restore() }
    @Shared(.rhoVoiceCredential) var credential
    @Shared(.savedServer) var savedServer
    $credential.withLock { $0 = RhoVoiceCredential(gateway: "https://voice.example", token: "secret") }
    $savedServer.withLock { $0 = nil }
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
      $0.rhoVoice.catalog = { _ in Issue.record("The old gateway was asked"); return .listed(.empty) }
      $0.rhoVoice.entitlement = { _ in Issue.record("The old gateway was asked"); return .entitled(RhoVoiceUsage(tiers: [])) }
    }

    await store.send(.task)
    await store.finish()
    #expect(credential == .empty)
    #expect(RhoVoiceConfiguration.current() == nil)
  }

  @Test func aNewerProbeWinsOverAnOlderLaunchAnswer() async {
    let restore = preserve(); defer { restore() }
    let configuration = RhoVoiceConfiguration(gateway: "https://voice.example", token: "secret")!
    @Shared(.rhoVoiceCredential) var credential
    @Shared(.rhoVoiceCatalogAnswer) var answer
    @Shared(.rhoVoiceEntitlement) var entitlement
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    $credential.withLock { $0 = RhoVoiceCredential(gateway: configuration.gateway, token: configuration.token) }
    $epoch.withLock { $0 = 1 }
    let app = TestStore(initialState: AppFeature.State()) { AppFeature() }

    // The newer denial wins even though the older launch answer lands last.
    $epoch.withLock { $0 = 2 }
    RhoVoiceReadiness.publish(
      generation: 2, configuration: configuration, answer: .unauthorized, entitlement: .signInRequired
    )
    await app.send(.rhoVoiceReadinessRefreshed(1, configuration, .unsupported, .unknown))
    #expect(answer == .unauthorized)
    #expect(entitlement == .signInRequired)
    await app.finish()
  }

  @Test func callRefusalSupersedesAnInFlightProbeForTheSameConfiguration() async {
    let restore = preserve(); defer { restore() }
    let configuration = RhoVoiceConfiguration(gateway: "https://voice.example", token: "secret")!
    @Shared(.rhoVoiceCredential) var credential
    @Shared(.rhoVoiceEntitlement) var entitlement
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    $credential.withLock { $0 = RhoVoiceCredential(gateway: configuration.gateway, token: configuration.token) }
    $epoch.withLock { $0 = 7 }
    RhoVoiceEntitlement.recordFailure(RhoVoiceError.limited(message: "Limit reached"), configuration: configuration)
    #expect(epoch == 8)

    RhoVoiceReadiness.publish(
      generation: 7, configuration: configuration,
      answer: .unsupported, entitlement: .entitled(RhoVoiceUsage(tiers: []))
    )
    #expect(entitlement == .limited("Limit reached"))
    @Shared(.rhoVoiceUsage) var usage: RhoVoiceUsage?
    #expect(usage == nil)
  }

  @Test func lateLaunchProbeCannotOverwriteAnotherAccount() async {
    let restore = preserve(); defer { restore() }
    let oldConfiguration = RhoVoiceConfiguration(gateway: "https://old.example", token: "old")!
    @Shared(.rhoVoiceCredential) var credential
    @Shared(.rhoVoiceCatalogAnswer) var answer
    @Shared(.rhoVoiceEntitlement) var entitlement
    $credential.withLock { $0 = RhoVoiceCredential(gateway: "https://new.example", token: "new") }
    $answer.withLock { $0 = .noAnswer }
    $entitlement.withLock { $0 = .unknown }
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() }

    await store.send(.rhoVoiceReadinessRefreshed(
      1, oldConfiguration, .unsupported, .entitled(RhoVoiceUsage(tiers: []))
    ))
    #expect(answer == .noAnswer)
    #expect(entitlement == .unknown)
    await store.finish()
  }
}
