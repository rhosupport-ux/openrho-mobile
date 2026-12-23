import ComposableArchitecture
import SwiftUI

/// What a call from here still needs. The sheet says what to do now.
nonisolated enum TalkNeed: String, Equatable, Identifiable, Sendable {
  /// Nothing: the first tap on the wave, which says what a call is.
  case first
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
    case .onDevice, .server(.rhobearOmni), .phoneKey: return .ready
    case .server:
      let (broker, readiness) = voiceBroker
      guard let server = broker.server else { return .noKey }
      return readiness.state(of: server, provider: broker.provider)
    }
  }

  /// Whether the wave stands in the empty message box and Call in the drawer: not while it is known that
  /// nothing could answer. Settings › Voice says what a call needs.
  var offersTalk: Bool {
    @Dependency(\.freeTalk) var freeTalk
    if freeTalk.isOffered() { return true }
    return switch talkState {
    case .noKey, .needsUpdate: false
    case .ready, .unknown, .offline: true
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
      case .ready where state.voiceRoute == .onDevice && !state.talkIntroduced: return needTalk(.first, &state)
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

    case .talkFreeTapped:
      haptics.play(.tap)
      state.$talkIntroduced.withLock { $0 = true }
      if !state.talksFree { state.$talkWay.withLock { $0 = .free } }
      state.talksAfterSetup = true
      state.talkNeed = nil
      return .none

    case .talkSetupClosed:
      if state.talksAfterSetup {
        state.talksAfterSetup = false
        return state.voice == nil ? startTalk(&state) : .none
      }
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

/// The sheet over the session: the first time, and when the picked voice can't call yet.
struct TalkSetupSheet: ViewModifier {
  @Bindable var store: StoreOf<SessionFeature>

  func body(content: Content) -> some View {
    content.sheet(item: $store.talkNeed, onDismiss: { store.send(.talkSetupClosed) }) { need in
      TalkSetupView(need: need, onTalk: { store.send(.talkFreeTapped) }, onContinue: { store.send(.talkSetupTapped) })
    }
  }
}

/// What a call is, and Start Talking. When the voice that was picked can't call yet it says why, and the free
/// way starts all the same; a build without the free way says what the call needs instead.
struct TalkSetupView: View {
  let need: TalkNeed
  let onTalk: () -> Void
  let onContinue: () -> Void
  /// Whether speech becomes words on this device; nil until iOS has said.
  @State private var staysHere: Bool?
  @Dependency(\.freeTalk) private var freeTalk

  private var isFree: Bool { freeTalk.isOffered() }

  private var whatsMissing: String? {
    guard isFree else {
      return switch need {
      case .first: String?.none
      case .update: "The voice you picked needs a newer OpenRho. Update it on your computer, then tap the wave again."
      case .voice: "The voice you picked has no key yet. Add it in OpenRho on your computer, or pick another voice."
      case .key: "A live voice model needs a key. Paste your own OpenAI key once and talk."
      }
    }
    switch need {
    case .first: nil
    case .update: "The voice you picked needs a newer OpenRho on your computer. Until then you can talk for free."
    case .voice: "The voice you picked has no key yet. Until then you can talk for free."
    case .key: "Your own key isn’t added yet. Until then you can talk for free."
    }
  }

  /// The other way, never the only one.
  private var otherWay: String? {
    switch need {
    case .first, .update: nil
    case .voice: "Open Voice Settings"
    case .key: "Add Your Key"
    }
  }

  private var whoHears: String {
    staysHere == false
      ? "No key needed. Apple turns your speech into words on its servers, because this \(ThisDevice.name) can’t do that itself in your language. The words go to this session."
      : "Free, no key needed. Your voice stays on this \(ThisDevice.name); only the words go to this session."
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
        if let whatsMissing { Text(whatsMissing) }
        if isFree {
          Text("Say what you want and pause: Rho answers out loud. Talk over it, or tap the ball, to stop it.")
          Text(whoHears)
            .foregroundStyle(.secondary)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 32)
    }
    .scrollBounceBehavior(.basedOnSize)
    .safeAreaInset(edge: .bottom, spacing: 16) {
      VStack(spacing: 12) {
        if isFree {
          Button(action: onTalk) {
            Text("Start Talking").frame(maxWidth: .infinity)
          }
          .openCodePrimaryButton()
          .accessibilityIdentifier("talk-start")
        } else {
          Button(action: onContinue) {
            Text(need == .key ? "Add Your Key" : "Open Voice Settings").frame(maxWidth: .infinity)
          }
          .openCodePrimaryButton()
          .accessibilityIdentifier("talk-continue")
        }
        if isFree, let otherWay {
          Button(action: onContinue) {
            Text(otherWay).frame(maxWidth: .infinity)
          }
          .openCodeSecondaryButton()
          .accessibilityIdentifier("talk-continue")
        }
      }
      .padding(.horizontal, 24)
      .padding(.bottom, 8)
    }
    .task { staysHere = await FreeCallEars.speechStaysHere() }
    .presentationDetents([.fraction(0.62), .large])
    .presentationDragIndicator(.visible)
    .screenName("Talk Setup")
  }
}
