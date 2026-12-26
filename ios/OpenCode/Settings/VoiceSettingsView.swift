// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import ComposableArchitecture
import CryptoKit
import SwiftUI

@Reducer
struct VoiceSettingsFeature {
  @ObservableState
  struct State: Equatable {
    /// The server calls start from; the last one used when nil.
    var server: OpenCodeServer?
    var sessions: [OpenCodeSession] = []
    @Shared(.serverVoiceSupportByServer) var serverVoiceSupportByServer: [String: ServerVoiceSupport]
    @Shared(.savedServer) var savedServer: OpenCodeServer?
    @Shared(.savedServers) var savedServers
    @Shared(.cachedHomeSnapshots) var cachedHomeSnapshots: [String: CachedHomeSnapshot]
    @Shared(.experimental(.voiceSessionDelegator)) var voiceSessionDelegatorExperiment = false
    @Shared(.voiceDelegatorChoice) var voiceDelegatorChoice = .builtIn
    @Shared(.serverVoiceProvider) var serverVoiceProvider = .openAI
    @Shared(.voiceServerChoice) var voiceServer
    /// Each saved server's voice models, the connected one's too, by `persistenceID`, as it last answered.
    @Shared(.voiceModelsByServer) var voiceModelsByServer: [String: ServerVoiceModelsAnswer]
    @Shared(.voiceModeEnabled) var voiceModeEnabled = false
    @Shared(.voiceEngine) var voiceEngine = .gptLive
    @Shared(.callVoice) var callVoice = .default
    @Shared(.rhoVoiceOffer) var rhoVoiceOffer
    @Shared(.rhoVoice) var rhoVoice
    @Shared(.raiseToTalk) var raiseToTalk = false
    @Shared(.callSoundPack) var callSoundPack
    @Shared(.voiceTurns) var voiceTurns
    @Shared(.listenSpeed) var listenSpeed
    @Shared(.openAIAPIKey) var openAIAPIKey: String?
    @Shared(.xaiAPIKey) var xaiAPIKey: String?
    @Shared(.verifiedVoiceKeyFingerprint) var verifiedKeyFingerprint: String?
    @Shared(.talkWay) var talkWay
    @Shared(.voiceMakersByServer) var voiceMakersByServer: [String: VoiceMakerPicks]
    /// The computer's makers, as it last answered.
    var makersAnswer: VoiceMakersAnswer = .noAnswer
    /// Each maker's models, as it last answered, by maker.
    var makerModels: [String: VoiceMakerModelsAnswer] = [:]
    /// Each model's voices, by "maker|model".
    var makerVoices: [String: VoiceMakerVoicesAnswer] = [:]
    /// The sample playing now, by "maker|model|voice": a second tap stops it.
    var previewingMakerVoice: String?
    var makerSampleError: String?
    var isEditingKey = false
    var revealsKey = false
    var isCheckingKey = false
    var keyVerificationError: String?
    /// Your OpenAI Account is on screen: the key edited there is OpenAI's,
    /// whatever model calls use.
    var showsOpenAIAccount = false
    var previewingVoice: CallVoice?
    var previewError: String?
    init(server: OpenCodeServer? = nil, sessions: [OpenCodeSession] = []) {
      self.server = server
      self.sessions = sessions
    }

    /// The model whose key is edited and verified.
    var keyEngine: VoiceEngine {
      showsOpenAIAccount && voiceEngine.provider != .openAI ? .gptLive : voiceEngine
    }

    var activeProvider: VoiceProvider {
      keyEngine.provider
    }

    /// The model alone while Voice Provider names who runs it.
    var modelRowValue: String {
      showsProviderRow ? voiceEngine.title : voiceEngine.providerModelTitle
    }

    /// The Voice Provider row stands in for the key row. Grok always uses
    /// this iPhone's xAI key, so it keeps its key row; RHOBEAR Omni runs at RHOBEAR alone.
    var showsProviderRow: Bool { voiceEngine != .grok && voiceEngine != .rhobearOmni }

    /// The models to pick from: RHOBEAR Omni only while RHOBEAR offers it to this account.
    var pickableEngines: [VoiceEngine] {
      VoiceProvider.callable.flatMap(\.engines) + (rhoVoiceOffer == nil ? [] : [.rhobearOmni])
    }

    /// The picked Omni voice; nil is Rho's own.
    var pickedRhoVoice: RhoVoice? { rhoVoiceOffer?.voice(rhoVoice) }

    var offersFreeTalk: Bool {
      @Dependency(\.freeTalk) var freeTalk
      return freeTalk.isOffered()
    }

    /// Calls run on this device alone; `route` is the way with a key.
    var talksFree: Bool { TalkWay.isFree(talkWay, hasPhoneKey: hasOpenAIKey, voiceServer: voiceServer) }

    /// A live voice model could take a call now.
    var ownKeyIsReady: Bool { showsProviderRow ? providerCatalog.active.isReady : route.isAvailable }

    /// What the person picked for `part` on the computer in front.
    func makerPick(_ part: VoiceMakerPart) -> VoiceMakerPick? {
      guard let server = connectedServer else { return nil }
      return voiceMakersByServer[server.persistenceID]?[part]
    }

    /// Whether the computer knows the makers at all: a 404 shows today's page.
    var showsVoiceMakers: Bool { makersAnswer.showsMakers }

    var serverVoiceSupport: ServerVoiceSupport {
      broker.support(in: serverVoiceSupportByServer)
    }

    var route: VoiceRoute {
      broker.route(
        engine: voiceEngine, support: serverVoiceSupport, hasOpenAIKey: hasOpenAIKey,
        hasXAIKey: !(xaiAPIKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      )
    }

    var keyRowTitle: String {
      keySource.rowTitle
    }

    var activeAPIKey: String {
      (keyEngine.apiKey(openAI: openAIAPIKey, xAI: xaiAPIKey) ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isActiveKeyVerified: Bool {
      keyEngine.hasVerifiedAPIKey(
        openAI: openAIAPIKey,
        xAI: xaiAPIKey,
        verifiedFingerprint: verifiedKeyFingerprint
      )
    }

    var keyStatus: VoiceKeyStatus {
      if case let .server(providerName) = keySource {
        return .onServer(providerName: providerName)
      }
      if keySource == .openCode || keySource == .rhobear { return .onServer(providerName: "Signed In") }
      guard !activeAPIKey.isEmpty else { return .missing }
      if isCheckingKey { return .checking }
      if keyVerificationError != nil { return .invalid }
      if isActiveKeyVerified { return .verified }
      return .saved
    }

    var keyBadgeTitle: String {
      keyStatus.badgeTitle
    }

    var canPreviewVoices: Bool {
      !activeAPIKey.isEmpty
    }

    var previewDisabledHint: String? {
      canPreviewVoices ? nil : "Add your \(activeProvider.name) key to preview voices"
    }
  }

  @CasePathable
  enum Action: Equatable {
    case task
    case voiceModeEnabledChanged(Bool)
    case voiceEngineChanged(VoiceEngine)
    case talkWaySelected(TalkWay)
    case routeChanged
    case keyRowTapped
    case apiKeyEdited(String)
    case toggleRevealKeyTapped
    case verifyKeyTapped
    case keyVerificationFinished(key: String, model: String, Result<String, RealtimePreflightError>)
    case callVoiceSelected(CallVoice)
    case previewVoiceTapped(CallVoice)
    case voicePreviewFinished(CallVoice)
    case voicePreviewFailed(CallVoice)
    case voicePickerDisappeared
    case raiseToTalkChanged(Bool)
    case callSoundPackSelected(VoiceCallSoundPack)
    case turnsChanged(VoiceTurns)
    case listenSpeedPicked(Double)
    case providerPageAppeared
    case openAIAccountShown(Bool)
    case voiceModelsLoaded(serverID: String, asked: Int, ServerVoiceModelsAnswer)
    case voiceDelegatorChoiceChanged(VoiceDelegatorChoice)
    case delegatorPageAppeared
    case delegatorSessionsLoaded([OpenCodeSession])
    case makersAsked
    case makersLoaded(VoiceMakersAnswer)
    case makerModelsAsked(String)
    case makerModelsLoaded(maker: String, VoiceMakerModelsAnswer)
    case makerVoicesAsked(maker: String, model: String)
    case makerVoicesLoaded(maker: String, model: String, VoiceMakerVoicesAnswer)
    case makerChoiceMade(part: VoiceMakerPart, VoiceMakerPick)
    case makerChoiceCleared(VoiceMakerPart)
    case makerSampleTapped(maker: VoiceMaker, model: String, voice: VoiceMakerVoice)
    case makerSampleFinished
    case makerSampleFailed(String)
    case makerSampleStopped
    case makerKeyPageOpened(String)
  }

  nonisolated enum CancelID: Hashable, Sendable {
    case verifyKey
    case voicePreview
    case voiceModels(serverID: String)
    case delegatorSessions
    case makers
    case makerModels(String)
    case makerVoices(String)
    case makerSample
  }

  @Dependency(\.continuousClock) private var clock
  @Dependency(\.realtimePreflight) private var realtimePreflight
  @Dependency(\.voicePreview) private var voicePreview
  @Dependency(\.serverVoice) var serverVoice
  @Dependency(\.openCodeClient) private var openCodeClient
  @Dependency(\.computerSpeech) private var computerSpeech
  @Dependency(\.openURL) private var openURL

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        let voiceServers = checkVoiceServers([state.connectedServer].compactMap { $0 })
        let makers = askMakers(&state)
        guard state.voiceModeEnabled, state.keySource.isPhoneKey else { return .merge(voiceServers, makers) }
        return .merge(voiceServers, makers, verifyCurrentKey(state: &state, debounce: true))

      case let .voiceModeEnabledChanged(on):
        if state.voiceModeEnabled != on {
          state.$voiceModeEnabled.withLock { $0 = on }
        }
        if !on {
          state.isEditingKey = false
          state.revealsKey = false
          state.isCheckingKey = false
          state.keyVerificationError = nil
          return .merge(
            .cancel(id: CancelID.verifyKey),
            stopPreview(&state)
          )
        }
        guard state.keySource.isPhoneKey else { return .none }
        return verifyCurrentKey(state: &state, debounce: true)

      case let .talkWaySelected(way):
        if state.talkWay != way { state.$talkWay.withLock { $0 = way } }
        return .none

      case let .voiceEngineChanged(engine):
        return pick(engine, state: &state)

      case .routeChanged:
        if !state.keySource.isPhoneKey {
          state.isEditingKey = false
          state.revealsKey = false
          state.isCheckingKey = false
          state.keyVerificationError = nil
          return .cancel(id: CancelID.verifyKey)
        }
        return .none

      case .keyRowTapped:
        guard state.keySource.isPhoneKey else { return .none }
        state.isEditingKey.toggle()
        if !state.isEditingKey {
          state.revealsKey = false
        }
        return .none

      case let .apiKeyEdited(rawValue):
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = trimmed.isEmpty ? nil : trimmed
        // One field for every key: it says whose it is, and calls move to that maker's model.
        let owner = VoiceKeyOwner(key: trimmed)
        if let refusal = owner?.refusal(onAccountPage: state.showsOpenAIAccount) {
          // Typed rather than pasted, its first letters were kept as an OpenAI key.
          if let begun = state.openAIAPIKey, trimmed.hasPrefix(begun) { state.$openAIAPIKey.withLock { $0 = nil } }
          state.isCheckingKey = false
          state.keyVerificationError = refusal
          return .cancel(id: CancelID.verifyKey)
        }
        var move = Effect<Action>.none
        if let engine = owner?.engine, engine.provider != state.activeProvider {
          // Typed rather than pasted, its first letters went to the other maker's key.
          if let begun = state.openAIAPIKey, trimmed.hasPrefix(begun) { state.$openAIAPIKey.withLock { $0 = nil } }
          if let begun = state.xaiAPIKey, trimmed.hasPrefix(begun) { state.$xaiAPIKey.withLock { $0 = nil } }
          move = pick(engine, state: &state)
        }
        // The selected model's provider: Your OpenAI Account edits it while a server takes calls too.
        let provider = state.activeProvider
        switch provider {
        case .openAI:
          if state.openAIAPIKey != saved {
            state.$openAIAPIKey.withLock { $0 = saved }
          }
        case .xAI:
          if state.xaiAPIKey != saved {
            state.$xaiAPIKey.withLock { $0 = saved }
          }
        // RHOBEAR's own voice never takes a key.
        case .rhobear:
          break
        }
        state.isCheckingKey = false
        state.keyVerificationError = nil
        state.previewError = nil
        if saved == nil {
          return .merge(
            .cancel(id: CancelID.verifyKey),
            stopPreview(&state)
          )
        }
        guard state.voiceModeEnabled else { return .merge(move, .cancel(id: CancelID.verifyKey)) }
        return .merge(move, verifyCurrentKey(state: &state, debounce: true))

      case .toggleRevealKeyTapped:
        state.revealsKey.toggle()
        return .none

      case .verifyKeyTapped:
        guard !state.activeAPIKey.isEmpty, !state.isCheckingKey else {
          return .none
        }
        return verifyCurrentKey(state: &state, debounce: false)

      case let .keyVerificationFinished(key, model, result):
        guard state.activeAPIKey == key, state.keyEngine.modelID == model else {
          return .none
        }
        state.isCheckingKey = false
        switch result {
        case let .success(fingerprint):
          state.keyVerificationError = nil
          if state.verifiedKeyFingerprint != fingerprint {
            state.$verifiedKeyFingerprint.withLock { $0 = fingerprint }
          }
        case let .failure(error):
          state.keyVerificationError = error.localizedDescription
        }
        return .none

      case let .callVoiceSelected(voice):
        guard state.callVoice != voice else { return .none }
        state.$callVoice.withLock { $0 = voice }
        return .none

      case let .previewVoiceTapped(voice):
        guard state.canPreviewVoices else { return .none }
        if state.previewingVoice == voice {
          return stopPreview(&state)
        }
        state.previewingVoice = voice
        state.previewError = nil
        let provider = state.activeProvider
        let apiKey = state.activeAPIKey
        return .run { send in
          do {
            try await voicePreview.play(voice, provider, apiKey)
            await send(.voicePreviewFinished(voice))
          } catch is CancellationError {
            return
          } catch {
            guard !Task.isCancelled else { return }
            await send(.voicePreviewFailed(voice))
          }
        }
        .cancellable(id: CancelID.voicePreview, cancelInFlight: true)

      case let .voicePreviewFinished(voice):
        if state.previewingVoice == voice {
          state.previewingVoice = nil
        }
        return .none

      case let .voicePreviewFailed(voice):
        if state.previewingVoice == voice {
          state.previewingVoice = nil
        }
        state.previewError = VoicePreviewError.failed.localizedDescription
        return .none

      case .voicePickerDisappeared:
        state.previewError = nil
        return stopPreview(&state)

      case let .raiseToTalkChanged(on):
        guard state.raiseToTalk != on else { return .none }
        state.$raiseToTalk.withLock { $0 = on }
        return .none

      case let .callSoundPackSelected(pack):
        guard state.callSoundPack != pack else { return .none }
        state.$callSoundPack.withLock { $0 = pack }
        return .none

      case let .turnsChanged(turns):
        guard state.voiceTurns != turns else { return .none }
        state.$voiceTurns.withLock { $0 = turns }
        return .none

      case let .listenSpeedPicked(speed):
        guard state.listenSpeed != speed else { return .none }
        state.$listenSpeed.withLock { $0 = speed }
        return .none

      case let .openAIAccountShown(shown):
        state.showsOpenAIAccount = shown
        return .none

      case .providerPageAppeared:
        return checkVoiceServers(state.otherSavedServers)

      case let .voiceModelsLoaded(serverID, epoch, answer):
        VoiceModelsCache.record(answer, serverID: serverID, asked: epoch)
        return .none

      case let .voiceDelegatorChoiceChanged(choice):
        guard state.voiceDelegatorChoice != choice else { return .none }
        state.$voiceDelegatorChoice.withLock { $0 = choice }
        return .none

      case .delegatorPageAppeared:
        guard let server = state.connectedServer else { return .none }
        return .run { [openCodeClient] send in
          guard let snapshot = try? await openCodeClient.homeSnapshot(server), !Task.isCancelled else { return }
          await send(.delegatorSessionsLoaded(snapshot.sessions))
        }
        .cancellable(id: CancelID.delegatorSessions, cancelInFlight: true)

      case let .delegatorSessionsLoaded(sessions):
        state.sessions = sessions
        return .none

      case .makersAsked:
        return askMakers(&state)

      case let .makersLoaded(answer):
        state.makersAnswer = answer
        return .none

      case let .makerModelsAsked(maker):
        guard let server = state.connectedServer else { return .none }
        return .run { [computerSpeech] send in
          let answer = await computerSpeech.models(server, maker)
          await send(.makerModelsLoaded(maker: maker, answer))
        }
        .cancellable(id: CancelID.makerModels(maker), cancelInFlight: true)

      case let .makerModelsLoaded(maker, answer):
        state.makerModels[maker] = answer
        return .none

      case let .makerVoicesAsked(maker, model):
        guard let server = state.connectedServer else { return .none }
        let key = VoiceMakerSample.key(maker: maker, model: model, voice: "")
        return .run { [computerSpeech] send in
          let answer = await computerSpeech.voices(server, maker, model)
          await send(.makerVoicesLoaded(maker: maker, model: model, answer))
        }
        .cancellable(id: CancelID.makerVoices(key), cancelInFlight: true)

      case let .makerVoicesLoaded(maker, model, answer):
        state.makerVoices[VoiceMakerSample.key(maker: maker, model: model, voice: "")] = answer
        return .none

      case let .makerChoiceMade(part, pick):
        guard let server = state.connectedServer else { return .none }
        state.$voiceMakersByServer.withLock { picks in
          var forServer = picks[server.persistenceID] ?? VoiceMakerPicks()
          forServer[part] = pick
          picks[server.persistenceID] = forServer
        }
        state.makerSampleError = nil
        return stopMakerSample(&state)

      case let .makerChoiceCleared(part):
        guard let server = state.connectedServer else { return .none }
        state.$voiceMakersByServer.withLock { picks in
          guard var forServer = picks[server.persistenceID] else { return }
          forServer[part] = nil
          picks[server.persistenceID] = forServer.isEmpty ? nil : forServer
        }
        return stopMakerSample(&state)

      case let .makerSampleTapped(maker, model, voice):
        guard let server = state.connectedServer else { return .none }
        let key = VoiceMakerSample.key(maker: maker.id, model: model, voice: voice.id)
        if state.previewingMakerVoice == key { return stopMakerSample(&state) }
        state.previewingMakerVoice = key
        state.makerSampleError = nil
        return .run { [computerSpeech] send in
          do {
            // The maker's own recording costs nothing.
            let clip = if let address = voice.sample {
              try await computerSpeech.sample(address)
            } else {
              try await computerSpeech.speak(server, VoiceSpeechRequest(
                maker: maker.id, model: model, voice: voice.id, text: VoiceMakerWire.sampleText
              ))
            }
            try await computerSpeech.play(clip)
            await send(.makerSampleFinished)
          } catch is CancellationError {
            return
          } catch {
            guard !Task.isCancelled else { return }
            AppLog.voice.error("Voice maker sample failed: \(VoiceCallUserMessage.diagnosticSummary(for: error))")
            await send(.makerSampleFailed(VoiceMakerSay.why(error, maker: maker.name)))
          }
        }
        .cancellable(id: CancelID.makerSample, cancelInFlight: true)

      case .makerSampleFinished:
        state.previewingMakerVoice = nil
        return .none

      case let .makerSampleFailed(why):
        state.previewingMakerVoice = nil
        state.makerSampleError = why
        return .none

      case .makerSampleStopped:
        state.makerSampleError = nil
        return stopMakerSample(&state)

      case let .makerKeyPageOpened(address):
        guard let url = URL(string: address) else { return .none }
        return .run { _ in await openURL(url) }
      }
    }
  }

  private func askMakers(_ state: inout State) -> Effect<Action> {
    guard let server = state.connectedServer else { return .none }
    return .run { [computerSpeech] send in
      let answer = await computerSpeech.makers(server)
      await send(.makersLoaded(answer))
    }
    .cancellable(id: CancelID.makers, cancelInFlight: true)
  }

  private func stopMakerSample(_ state: inout State) -> Effect<Action> {
    guard state.previewingMakerVoice != nil else { return .none }
    state.previewingMakerVoice = nil
    return .merge(
      .cancel(id: CancelID.makerSample),
      .run { [computerSpeech] _ in await computerSpeech.stop() }
    )
  }

  private func pick(_ engine: VoiceEngine, state: inout State) -> Effect<Action> {
    @Shared(.voiceEngineMigratedToGPTLive) var migrated = false
    if !migrated {
      $migrated.withLock { $0 = true }
    }
    let previousProvider = state.activeProvider
    if state.voiceEngine != engine {
      state.$voiceEngine.withLock { $0 = engine }
    }
    if previousProvider != engine.provider {
      state.revealsKey = false
    }
    state.isCheckingKey = false
    state.keyVerificationError = nil
    state.previewError = nil
    let stopEffect = stopPreview(&state)
    guard state.voiceModeEnabled, state.keySource.isPhoneKey else {
      return .merge(.cancel(id: CancelID.verifyKey), stopEffect)
    }
    return .merge(stopEffect, verifyCurrentKey(state: &state, debounce: true))
  }

  private func stopPreview(_ state: inout State) -> Effect<Action> {
    guard state.previewingVoice != nil else { return .none }
    state.previewingVoice = nil
    return .merge(
      .cancel(id: CancelID.voicePreview),
      .run { _ in
        await voicePreview.stop()
      }
    )
  }

  private func verifyCurrentKey(state: inout State, debounce: Bool) -> Effect<Action> {
    let key = state.activeAPIKey
    let model = state.keyEngine.modelID
    guard !key.isEmpty else {
      state.isCheckingKey = false
      state.keyVerificationError = nil
      return .cancel(id: CancelID.verifyKey)
    }
    let fingerprint = VoiceKeyFingerprint.make(key: key, model: model)
    if debounce, state.verifiedKeyFingerprint == fingerprint {
      state.isCheckingKey = false
      state.keyVerificationError = nil
      return .cancel(id: CancelID.verifyKey)
    }
    state.isCheckingKey = !debounce
    state.keyVerificationError = nil
    return .run { send in
      do {
        if debounce {
          try await clock.sleep(for: .milliseconds(800))
        }
        try Task.checkCancellation()
        try await realtimePreflight.verify(key, model)
        await send(.keyVerificationFinished(key: key, model: model, .success(fingerprint)))
      } catch is CancellationError {
        return
      } catch let preflightError as RealtimePreflightError {
        guard !Task.isCancelled else { return }
        await send(.keyVerificationFinished(key: key, model: model, .failure(preflightError)))
      } catch {
        guard !Task.isCancelled else { return }
        AppLog.voice.error("Voice key verification failed: \(VoiceCallUserMessage.diagnosticSummary(for: error))")
        let message: String
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
          message = VoiceCallUserMessage.sanitizeDisplayMessage(description, fallback: "Couldn’t verify API key")
        } else {
          message = "Couldn’t verify API key"
        }
        await send(.keyVerificationFinished(
          key: key,
          model: model,
          .failure(.service(message))
        ))
      }
    }
    .cancellable(id: CancelID.verifyKey, cancelInFlight: true)
  }
}

/// Settings → Voice → Voice: the voices the selected model offers, each with a
/// preview button that speaks a short cached TTS sample.
struct CallVoicePicker: View {
  @Bindable var store: StoreOf<VoiceSettingsFeature>
  var send: (HomeFeature.SettingsAction) -> Void = { _ in }

  init(
    store: StoreOf<VoiceSettingsFeature>,
    send: @escaping (HomeFeature.SettingsAction) -> Void = { _ in }
  ) {
    self.store = store
    self.send = send
  }

  /// The row's value: the voice calls will use, and the saved one when the
  /// model doesn't offer it. Another provider's voice is never offered, so
  /// it goes unmentioned.
  static func rowValue(_ saved: CallVoice, engine: VoiceEngine) -> String {
    let voice = saved.resolved(for: engine)
    return isMissing(saved, on: engine) ? "\(voice.title) · \(saved.title) unavailable" : voice.title
  }

  /// A saved voice from the engine's own provider that the engine lacks.
  static func isMissing(_ saved: CallVoice, on engine: VoiceEngine) -> Bool {
    saved.provider == engine.provider && !saved.isSupported(by: engine)
  }

  var body: some View {
    let engine = store.voiceEngine
    let selected = store.callVoice.resolved(for: engine)
    List {
      if let previewError = store.previewError {
        Section {
          Label(previewError, systemImage: "exclamationmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(ThemePalette.stopped)
            .accessibilityIdentifier("voice-preview-error")
        }
      }
      Section {
        ForEach(CallVoice.supported(by: engine)) { voice in
          voiceRow(voice, isSelected: voice == selected)
          if voice == selected { CallWaitsNote(.voice) { send(.restartCall) } }
        }
      } footer: {
        Text(footerText(selected: selected, engine: engine))
      }
    }
    .listSectionSpacing(.compact)
    .navigationTitle("Voice")
    .navigationBarTitleDisplayMode(.inline)
    .onDisappear {
      store.send(.voicePickerDisappeared)
    }
  }

  private func voiceRow(_ voice: CallVoice, isSelected: Bool) -> some View {
    let isPlaying = store.previewingVoice == voice
    return HStack(spacing: 8) {
      Button {
        store.send(.callVoiceSelected(voice))
        send(.callVoiceChanged(voice))
      } label: {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text(voice.title)
              .foregroundStyle(Color.primary)
            if let accent = voice.accent {
              Text(accent)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
            }
          }
          Spacer(minLength: 4)
          Image(systemName: "checkmark")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .opacity(isSelected ? 1 : 0)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("call-voice-\(voice.rawValue)")
      .accessibilityAddTraits(isSelected ? .isSelected : [])

      // Previews speak through the phone's own key.
      Button {
        store.send(.previewVoiceTapped(voice))
      } label: {
        ZStack {
          Circle()
            .fill(isPlaying ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06))
            .frame(width: 28, height: 28)
          Image(systemName: isPlaying ? "stop.fill" : "play.fill")
            .font(.system(size: 10.5, weight: .bold))
            .offset(x: isPlaying ? 0 : 0.75)
            .foregroundStyle(
              isPlaying
                ? Color.accentColor
                : store.canPreviewVoices ? Color.secondary : Color.secondary.opacity(0.38)
            )
        }
        .frame(width: 44, height: 44)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .disabled(!store.canPreviewVoices)
      .padding(.vertical, -8)
      .padding(.trailing, -8)
      .accessibilityLabel(isPlaying ? "Stop \(voice.title) preview" : "Preview \(voice.title)")
      .accessibilityValue(isPlaying ? "Playing" : "")
      .accessibilityHint(store.previewDisabledHint ?? "")
      .accessibilityIdentifier("voice-preview-\(voice.rawValue)")
    }
  }

  private func footerText(selected: CallVoice, engine: VoiceEngine) -> String {
    if !store.canPreviewVoices {
      return "Add your \(store.activeProvider.name) key in Voice settings to preview voices."
    }
    if Self.isMissing(store.callVoice, on: engine) {
      return "\(store.callVoice.title) isn’t available on \(engine.title), so calls use \(selected.title). Applies to your next call."
    }
    return "Applies to your next call."
  }
}

/// The verified-key check's fingerprint: Settings records it, and a call
/// skips its preflight when the key and model still match.
nonisolated enum VoiceKeyFingerprint {
  static func make(key: String, model: String) -> String {
    SHA256.hash(data: Data("\(model):\(key)".utf8)).map { String(format: "%02x", $0) }.joined()
  }
}
