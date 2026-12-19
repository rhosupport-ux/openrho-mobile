// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import ComposableArchitecture

/// Shared settings read by Home's call entry points, without loading a session.
@ObservableState
struct VoiceRoutePreferences: Equatable {
  @Shared(.voiceModeEnabled) var enabled = false
  @Shared(.voiceEngine) var engine = .gptLive
  @Shared(.openAIAPIKey) var openAIKey: String?
  @Shared(.xaiAPIKey) var xaiKey: String?
  @Shared(.serverVoiceProvider) var provider = .openAI
  @Shared(.voiceServerChoice) var voiceServer
  @Shared(.serverVoiceSupportByServer) var support: [String: ServerVoiceSupport]
  @Shared(.voiceModelsByServer) var voiceModels: [String: ServerVoiceModelsAnswer]
  /// Rho Omni's availability inputs (`RhoVoiceAvailability`): Home's call
  /// entry points resolve the same route the call itself would.
  @Shared(.rhoVoiceCredential) var rhoCredential
  @Shared(.rhoVoiceCatalogAnswer) var rhoCatalogAnswer: RhoVoiceCatalogAnswer?
  @Shared(.rhoVoiceEntitlement) var rhoEntitlement: RhoVoiceEntitlement?

  func route(server: OpenCodeServer) -> VoiceRoute {
    let hasOpenAIKey = !(openAIKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let (broker, _) = VoiceBroker.resolve(
      choice: voiceServer, provider: provider,
      connected: server, saved: VoiceFeature.savedServers,
      answers: voiceModels, support: support, hasOpenAIKey: hasOpenAIKey, engine: engine
    )
    return broker.route(
      engine: engine, support: broker.support(in: support), hasOpenAIKey: hasOpenAIKey,
      hasXAIKey: !(xaiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      rhoVoiceReady: RhoVoiceAvailability.resolve(
        gateway: rhoCredential.gateway, token: rhoCredential.token,
        answer: rhoCatalogAnswer, entitlement: rhoEntitlement
      ).isReady
    )
  }

  func isAvailable(server: OpenCodeServer) -> Bool {
#if DEBUG
    if VoiceLabDemo.isEnabled || VoiceLabDemo.hasStandInServer || VoiceLabDemo.labAPIKey != nil { return true }
#endif
    return enabled && route(server: server).isAvailable
  }
}
