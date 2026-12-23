// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import Sharing
import SwiftUI

/// Settings › Sessions › Sound Effects: off until asked for.
struct SoundEffectsSection: View {
  var send: (HomeFeature.SettingsAction) -> Void = { _ in }
  @Shared(.experimental(.soundEffects)) private var isOn

  var body: some View {
    Section {
      Toggle("Sound Effects", isOn: Binding { isOn } set: { send(.experimentalFeatureChanged(.soundEffects, $0)) })
        .accessibilityIdentifier("settings-sound-effects")
      if isOn { SoundEffectsSettingsRows(send: send) }
    } footer: {
      Text("Soft sounds when a reply is ready or an agent needs you. They follow the ring switch and stay quiet during a call.")
    }
  }
}

/// Beneath the Sound Effects switch while it's on: how loud the sounds play,
/// and whether a send plays one.
struct SoundEffectsSettingsRows: View {
  var send: (HomeFeature.SettingsAction) -> Void = { _ in }
  @Shared(.soundEffectsVolume) private var volume
  @Shared(.soundEffectsSend) private var sendSound

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      LabeledContent("Volume", value: percent)
      Slider(
        value: Binding { volume } set: { send(.soundEffectsVolumeChanged($0)) },
        in: 0...1, step: 0.1
      ) {
        Text("Volume")
      } minimumValueLabel: {
        Image(systemName: "speaker.fill").accessibilityHidden(true)
      } maximumValueLabel: {
        Image(systemName: "speaker.wave.3.fill").accessibilityHidden(true)
      }
      .accessibilityLabel("Sound effects volume")
      .accessibilityValue(percent)
    }
    .accessibilityIdentifier("sound-effects-volume")

    Toggle("Send Sound", isOn: Binding { sendSound } set: { send(.soundEffectsSendChanged($0)) })
      .accessibilityIdentifier("sound-effects-send")
  }

  private var percent: String { volume.formatted(.percent.precision(.fractionLength(0))) }
}
