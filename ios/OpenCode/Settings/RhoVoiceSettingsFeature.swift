import ComposableArchitecture
import Foundation

/// Settings › Voice › RHOBEAR Omni's reducer: one origin-bound credential
/// record and the shared catalog probe. Every `@Shared` write happens here or
/// in the shared readiness publisher, never in the view.
@Reducer
struct RhoVoiceSettingsFeature {
  @ObservableState
  struct State: Equatable {
    @Shared(.rhoVoiceCredential) var credential = .empty
    @Shared(.rhoVoiceCatalogAnswer) var answer: RhoVoiceCatalogAnswer?
    @Shared(.rhoVoiceEntitlement) var entitlement: RhoVoiceEntitlement?
    @Shared(.rhoVoiceUsage) var usage: RhoVoiceUsage?
    @Shared(.rhoVoiceModel) var pickedModel = ""
    @Shared(.rhoVoice) var pickedVoice = ""
    /// The epoch of Settings' own probe while it is in flight.
    var checkingGeneration: Int?
    var revealsToken = false

    var gateway: String { credential.gateway }
    var token: String? { credential.token }
    var readinessEpoch: Int {
      @Shared(.rhoVoiceReadinessEpoch) var epoch
      return epoch
    }

    /// Checking only while Settings' probe is still the newest. Launch,
    /// foreground and call refusals share the epoch and the cancellation ID,
    /// so a superseded probe may be cancelled and never answer; it must not
    /// leave Refresh Catalog disabled.
    var isChecking: Bool {
      guard let checkingGeneration else { return false }
      return checkingGeneration == readinessEpoch
    }

    var availability: RhoVoiceAvailability {
      RhoVoiceAvailability.resolve(gateway: gateway, token: token, answer: answer, entitlement: entitlement)
    }

    var catalog: RhoVoiceCatalog? { answer?.catalog }

    var catalogModels: [RhoVoiceModelInfo] {
      (catalog?.engines ?? []).flatMap { $0.models ?? [] }
    }
  }

  enum Action: Equatable {
    case onAppear
    case refreshTapped
    case gatewayEdited(String)
    case tokenEdited(String)
    case modelPicked(String)
    case voicePicked(String)
    case revealTokenTapped
    case probeResponse(
      generation: Int,
      configuration: RhoVoiceConfiguration,
      answer: RhoVoiceCatalogAnswer,
      entitlement: RhoVoiceEntitlement
    )
  }

  @Dependency(\.rhoVoice) var rhoVoice

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .onAppear, .refreshTapped:
        return probe(&state)

      case let .gatewayEdited(gateway):
        guard gateway != state.gateway else { return .none }
        // Origin and token change in one record. A new origin always requires
        // explicit re-entry; a failed write leaves no usable in-memory pair.
        writeCredential(RhoVoiceCredential(gateway: gateway, token: nil), &state)
        clearSelections(&state)
        return probe(&state)

      case let .tokenEdited(text):
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = trimmed.isEmpty ? nil : trimmed
        guard saved != state.token else { return .none }
        writeCredential(RhoVoiceCredential(gateway: state.gateway, token: saved), &state)
        clearSelections(&state)
        return probe(&state)

      case let .modelPicked(model):
        guard model != state.pickedModel else { return .none }
        state.$pickedModel.withLock { $0 = model }
        return .none

      case let .voicePicked(voice):
        guard voice != state.pickedVoice else { return .none }
        state.$pickedVoice.withLock { $0 = voice }
        return .none

      case .revealTokenTapped:
        state.revealsToken.toggle()
        return .none

      case let .probeResponse(generation, configuration, answer, entitlement):
        // Settings' own probe has ended whether or not a newer one superseded it.
        if state.checkingGeneration == generation { state.checkingGeneration = nil }
        RhoVoiceReadiness.publish(
          generation: generation, configuration: configuration,
          answer: answer, entitlement: entitlement
        )
        return .none
      }
    }
  }

  /// Every producer uses the same epoch and cancellation identity. A late
  /// answer cannot overwrite a newer Settings, launch, or call-refusal state.
  private func probe(_ state: inout State) -> Effect<Action> {
    let generation = RhoVoiceReadiness.begin()
    if state.answer != nil { state.$answer.withLock { $0 = nil } }
    if state.entitlement != nil { state.$entitlement.withLock { $0 = nil } }
    if state.usage != nil { state.$usage.withLock { $0 = nil } }
    guard let configuration = RhoVoiceConfiguration.current() else {
      state.checkingGeneration = nil
      return .cancel(id: RhoVoiceReadinessCancelID.probe)
    }
    state.checkingGeneration = generation
    return .run { send in
      let answer = await rhoVoice.catalog(configuration)
      let entitlement = await rhoVoice.entitlement(configuration)
      await send(.probeResponse(
        generation: generation,
        configuration: configuration,
        answer: answer,
        entitlement: entitlement
      ))
    }
    .cancellable(id: RhoVoiceReadinessCancelID.probe, cancelInFlight: true)
  }

  private func writeCredential(_ credential: RhoVoiceCredential, _ state: inout State) {
    state.$credential.withLock { $0 = credential }
    guard state.$credential.saveError != nil else { return }
    // Sharing keeps the attempted value in memory after a failed save. Voice
    // deliberately does not: fail closed until a complete record can persist.
    state.$credential.withLock { $0 = .empty }
  }

  private func clearSelections(_ state: inout State) {
    if !state.pickedModel.isEmpty { state.$pickedModel.withLock { $0 = "" } }
    if !state.pickedVoice.isEmpty { state.$pickedVoice.withLock { $0 = "" } }
  }
}
