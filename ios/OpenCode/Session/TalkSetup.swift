import ComposableArchitecture
import SwiftUI

/// What a call from here still needs. The sheet says what to do now.
nonisolated enum TalkNeed: String, Equatable, Identifiable, Sendable {
  /// No voice key anywhere the call could run; an OpenAI key on this phone would start it.
  case key
  /// The voice or the computer that was picked can't call yet, and a key on this phone wouldn't change that.
  case voice
  /// The computer's OpenRho is older than voice calls.
  case update

  var id: String { rawValue }
}

extension SessionFeature.State {
  /// Whether Talk can call now, by what the computer that would run the call
  /// last said of its voices.
  var talkState: VoiceProviderState {
#if DEBUG
    if VoiceLabDemo.isEnabled || VoiceLabDemo.hasStandInServer || VoiceLabDemo.labAPIKey != nil { return .ready }
#endif
    switch voiceRoute {
    case .unavailable(.serverUnsupported): return .needsUpdate
    case .unavailable: return .noKey
    case .server(.rhobearOmni), .phoneKey: return .ready
    case .server:
      let (broker, readiness) = voiceBroker
      guard let server = broker.server else { return .noKey }
      return readiness.state(of: server, provider: broker.provider)
    }
  }

  /// What the sheet asks for when there is no key for the call: this phone's OpenAI key only when the
  /// call would really run on it.
  var missingTalkKey: TalkNeed {
    switch voiceRoute(hasOpenAIKey: true) {
    case .phoneKey(.gptLive), .phoneKey(.realtime): .key
    default: .voice
    }
  }
}

extension SessionFeature {
  /// The composer's wave, or the drawer's Call button. With a voice to call, it calls (and turns Voice on:
  /// a tap on the wave is the choice). Without one a sheet says what to do
  /// now; never an error. A computer that hasn't said what it has is asked
  /// once first.
  func reduceTalk(_ state: inout State, _ action: Action) -> Effect<Action> {
    switch action {
    case let .talkTapped(trigger):
      guard state.voice == nil, !state.isCheckingTalk else { return .none }
      state.talkTrigger = trigger
      switch state.talkState {
      case .ready: return startTalk(&state)
      case .noKey: return needTalk(state.missingTalkKey, &state)
      case .needsUpdate: return needTalk(.update, &state)
      case .unknown, .offline: return checkTalk(&state)
      }

    case let .talkChecked(serverID, epoch, answer):
      VoiceModelsCache.record(answer, serverID: serverID, asked: epoch)
      guard state.isCheckingTalk else { return .none }
      state.isCheckingTalk = false
      // Written something meanwhile, or a call came up: the tap has passed.
      guard state.voice == nil, state.talkTrigger != .composer || !state.hasPromptContent else { return .none }
      switch state.talkState {
      case .noKey: return needTalk(state.missingTalkKey, &state)
      case .needsUpdate: return needTalk(.update, &state)
      // It can't say, or can't be reached: the call finds out, and its own
      // card explains a connection.
      case .ready, .unknown, .offline: return startTalk(&state)
      }

    case .talkSetupTapped:
      haptics.play(.tap)
      state.continuesTalkSetup = true
      state.talkNeed = nil
      return .none

    case .talkSetupClosed:
      guard state.continuesTalkSetup else { return .none }
      state.continuesTalkSetup = false
      // Settings is a sheet too: it waits until this one has gone.
      let addsKeyHere = state.talkState != .needsUpdate && state.missingTalkKey == .key
      return .send(.delegate(.openVoiceSettings(addsKeyHere ? .account : .provider)))

    default:
      return .none
    }
  }

  private func startTalk(_ state: inout State) -> Effect<Action> {
    state.talkTrigger.log()
    if !state.voiceModeEnabled { state.$voiceModeEnabled.withLock { $0 = true } }
    return .send(.voiceTapped)
  }

  private func needTalk(_ need: TalkNeed, _ state: inout State) -> Effect<Action> {
    haptics.play(.tap)
    state.talkNeed = need
    return .none
  }

  private func checkTalk(_ state: inout State) -> Effect<Action> {
    guard let server = state.voiceBroker.broker.server else { return needTalk(state.missingTalkKey, &state) }
    @Dependency(\.serverVoice) var serverVoice
    state.isCheckingTalk = true
    let epoch = VoiceModelsCache.epoch(of: server.persistenceID)
    return .run { send in
      let models = await serverVoice.models(server)
      await send(.talkChecked(serverID: server.persistenceID, epoch: epoch, models.map(ServerVoiceModelsAnswer.listed) ?? .noAnswer))
    }
  }
}

/// The sheet over the session when Talk has no voice yet.
struct TalkSetupSheet: ViewModifier {
  @Bindable var store: StoreOf<SessionFeature>

  func body(content: Content) -> some View {
    content.sheet(item: $store.talkNeed, onDismiss: { store.send(.talkSetupClosed) }) { need in
      TalkSetupView(need: need, onContinue: { store.send(.talkSetupTapped) }, onNotNow: { store.talkNeed = nil })
    }
  }
}

/// What a call is and what to do now to have one. Built like
/// `VoiceAIConsentSheet`, which follows it before the first call.
struct TalkSetupView: View {
  let need: TalkNeed
  let onContinue: () -> Void
  let onNotNow: () -> Void

  private var whatToDo: String {
    switch need {
    case .update: "Update OpenRho on your computer, then come back and tap the wave again."
    case .voice: "The voice you picked has no key yet. See what it needs, or pick another one, in Voice Settings."
    case .key:
      "A call needs your own key: OpenAI on this \(ThisDevice.name), or OpenAI or Google in OpenRho on your computer. You add it once."
    }
  }

  private var button: String {
    need == .key ? "Add Your Key" : "Open Voice Settings"
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Image(systemName: "waveform")
          .font(.title.weight(.semibold))
          .foregroundStyle(.tint)
          .frame(width: 56, height: 56)
          .background(.tint.opacity(0.15), in: .rect(cornerRadius: 14))
          .accessibilityHidden(true)
        Text("Talk with Rho")
          .font(.title2.weight(.bold))
          .accessibilityAddTraits(.isHeader)
        Text("Speak with this chat’s agent and hear it answer.")
        Text(whatToDo)
          .foregroundStyle(.secondary)
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 32)
    }
    .scrollBounceBehavior(.basedOnSize)
    .safeAreaInset(edge: .bottom, spacing: 16) {
      VStack(spacing: 12) {
        Button(action: onContinue) {
          Text(button).frame(maxWidth: .infinity)
        }
        .openCodePrimaryButton()
        .accessibilityIdentifier("talk-continue")
        Button(action: onNotNow) {
          Text("Not Now").frame(maxWidth: .infinity)
        }
        .openCodeSecondaryButton()
        .accessibilityIdentifier("talk-not-now")
      }
      .padding(.horizontal, 24)
      .padding(.bottom, 8)
    }
    .presentationDetents([.fraction(0.55), .large])
    .screenName("Talk Setup")
  }
}
