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

  @Test func coldLaunchRefreshesReadinessAndReconcilesRetiredPicks() async {
    let restore = preserve(); defer { restore() }
    @Shared(.rhoVoiceCredential) var credential
    @Shared(.rhoVoiceCatalogAnswer) var answer
    @Shared(.rhoVoiceEntitlement) var entitlement
    @Shared(.rhoVoiceUsage) var usage
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    @Shared(.rhoVoiceModel) var model
    @Shared(.rhoVoice) var voice
    @Shared(.savedServer) var savedServer
    $credential.withLock { $0 = RhoVoiceCredential(gateway: "https://voice.example", token: "secret") }
    $answer.withLock { $0 = nil }
    $entitlement.withLock { $0 = nil }
    $model.withLock { $0 = "retired-model" }
    $voice.withLock { $0 = "retired-voice" }
    $savedServer.withLock { $0 = nil }
    let configuration = RhoVoiceConfiguration.current()!
    let catalog = RhoVoiceCatalog(
      engines: [RhoVoiceEngineInfo(id: "rho", models: [RhoVoiceModelInfo(id: "current-model")])],
      voices: [RhoVoiceOption(id: "current-voice")]
    )
    let expectedUsage = RhoVoiceUsage(tiers: [])
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
      $0.rhoVoice.catalog = { requested in
        #expect(requested == configuration)
        return .listed(catalog)
      }
      $0.rhoVoice.entitlement = { requested in
        #expect(requested == configuration)
        return .entitled(expectedUsage)
      }
    }

    await store.send(.task)
    await store.receive(.rhoVoiceReadinessRefreshed(epoch, configuration, .listed(catalog), .entitled(expectedUsage)))
    #expect(answer == .listed(catalog))
    #expect(entitlement == .entitled(expectedUsage))
    #expect(usage == expectedUsage)
    #expect(model.isEmpty)
    #expect(voice.isEmpty)
    await store.finish()
  }

  @Test func launchAndSettingsShareOneEpochAcrossOutOfOrderCompletion() async {
    let restore = preserve(); defer { restore() }
    let configuration = RhoVoiceConfiguration(gateway: "https://voice.example", token: "secret")!
    @Shared(.rhoVoiceCredential) var credential
    @Shared(.rhoVoiceCatalogAnswer) var answer
    @Shared(.rhoVoiceEntitlement) var entitlement
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    $credential.withLock { $0 = RhoVoiceCredential(gateway: configuration.gateway, token: configuration.token) }
    $epoch.withLock { $0 = 1 }
    let settings = TestStore(initialState: RhoVoiceSettingsFeature.State()) { RhoVoiceSettingsFeature() }
    let app = TestStore(initialState: AppFeature.State()) { AppFeature() }

    // The newer Settings denial wins even though the older launch answer lands last.
    $epoch.withLock { $0 = 2 }
    await settings.send(.probeResponse(
      generation: 2, configuration: configuration,
      answer: .unauthorized, entitlement: .signInRequired
    ))
    await app.send(.rhoVoiceReadinessRefreshed(1, configuration, .unsupported, .unknown))
    #expect(answer == .unauthorized)
    #expect(entitlement == .signInRequired)
    await settings.finish()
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
    let settings = TestStore(initialState: RhoVoiceSettingsFeature.State()) { RhoVoiceSettingsFeature() }

    await settings.send(.probeResponse(
      generation: 7, configuration: configuration,
      answer: .unsupported, entitlement: .entitled(RhoVoiceUsage(tiers: []))
    ))
    #expect(entitlement == .limited("Limit reached"))
    #expect(settings.state.usage == nil)
    await settings.finish()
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
