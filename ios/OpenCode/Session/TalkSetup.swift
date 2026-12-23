import ComposableArchitecture
import SwiftUI

extension SessionFeature {
  /// The composer's wave. With a voice to call, it calls (and turns Voice on:
  /// a tap on the wave is the choice). Without one it says what a call needs
  /// and opens the page where a key goes; never an error.
  func reduceTalk(_ state: inout State, _ action: Action) -> Effect<Action> {
    switch action {
    case .talkTapped:
      guard state.voice == nil else { return .none }
      guard state.canTalk else {
        haptics.play(.tap)
        state.showsTalkSetup = true
        return .none
      }
      CallTrigger.composer.log()
      if !state.voiceModeEnabled { state.$voiceModeEnabled.withLock { $0 = true } }
      return .send(.voiceTapped)

    case .talkKeyTapped:
      haptics.play(.tap)
      state.opensVoiceSettings = true
      state.showsTalkSetup = false
      return .none

    case .talkSetupClosed:
      // Settings is a sheet too: it waits until this one has gone.
      guard state.opensVoiceSettings else { return .none }
      state.opensVoiceSettings = false
      return .send(.delegate(.openVoiceSettings(.provider)))

    default:
      return .none
    }
  }
}

/// The sheet over the session when Talk has no voice yet.
struct TalkSetupSheet: ViewModifier {
  @Bindable var store: StoreOf<SessionFeature>

  func body(content: Content) -> some View {
    content.sheet(isPresented: $store.showsTalkSetup, onDismiss: { store.send(.talkSetupClosed) }) {
      TalkSetupView(onUseKey: { store.send(.talkKeyTapped) }, onNotNow: { store.showsTalkSetup = false })
    }
  }
}

/// What a call is, what it needs, and the one way to set it up. Built like
/// `VoiceAIConsentSheet`, which follows it before the first call.
struct TalkSetupView: View {
  let onUseKey: () -> Void
  let onNotNow: () -> Void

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
        Text("A call needs your own key: OpenAI or Google on your computer, or OpenAI on this \(ThisDevice.name). You add it once.")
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
        Button(action: onUseKey) {
          Text("Use Your Own Key").frame(maxWidth: .infinity)
        }
        .openCodePrimaryButton()
        .accessibilityIdentifier("talk-use-key")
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
