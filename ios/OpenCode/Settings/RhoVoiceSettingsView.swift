import ComposableArchitecture
import SwiftUI

/// Settings › Voice › RHOBEAR Omni: the voice gateway, the RHOBEAR account
/// token, and what the gateway's catalog offers (engines, models, voices).
///
/// Nothing is hard-coded: the person sets the gateway, the catalog probe lists
/// what the account may use, and picks are stored as IDs (`rho-voice-model`,
/// `rho-voice-voice`) that `VoiceFeature+Start` sends at call time. Until the
/// gateway is configured and answers, the page says so — never a fake ready.
struct RhoVoiceSettingsView: View {
  @State private var store = Store(initialState: RhoVoiceSettingsFeature.State()) {
    RhoVoiceSettingsFeature()
  }

  var body: some View {
    List {
      Section {
        TextField(
          "https://",
          text: Binding(get: { store.gateway }, set: { store.send(.gatewayEdited($0)) }),
          prompt: Text("Gateway URL")
        )
        .keyboardType(.URL)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .accessibilityIdentifier("rho-gateway-field")
        HStack {
          Group {
            if store.revealsToken {
              TextField("Account token", text: tokenBinding, prompt: Text("Account token"))
            } else {
              SecureField("Account token", text: tokenBinding, prompt: Text("Account token"))
            }
          }
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          Button {
            store.send(.revealTokenTapped)
          } label: {
            Image(systemName: store.revealsToken ? "eye.slash" : "eye")
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(store.revealsToken ? "Hide token" : "Show token")
        }
        // The token, revealed or about to be, out of every screenshot.
        .hidesFromScreenshots()
        .accessibilityIdentifier("rho-token-field")
      } header: {
        Text("RHOBEAR Voice Gateway")
      } footer: {
        Text("Calls are negotiated with this gateway and billed to your RHOBEAR account. The token is stored in this iPhone’s keychain.")
      }

      Section {
        LabeledContent("Status", value: store.availability.label)
        if case let .unavailable(message) = store.availability {
          Text(message)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        Button {
          store.send(.refreshTapped)
        } label: {
          HStack(spacing: 6) {
            if store.isChecking { ProgressView().controlSize(.small) }
            Text(store.isChecking ? "Checking…" : "Refresh Catalog")
          }
        }
        .disabled(store.isChecking || rhoVoiceGatewayURL(store.gateway) == nil)
        .accessibilityIdentifier("rho-catalog-refresh")
        switch store.answer {
        case .unsupported:
          Text("This gateway doesn’t list models or voices. Calls still work; the server chooses them for your tier.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        case .noAnswer:
          Text("Couldn’t reach the gateway. Check the URL and your connection.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        case .unauthorized:
          Text("The account token wasn’t accepted. Sign in again.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        case .listed, nil:
          EmptyView()
        }
      } header: {
        Text("Catalog")
      }

      if store.catalog != nil, !store.catalogModels.isEmpty {
        Section("Model") {
          Picker("Model", selection: Binding(get: { store.pickedModel }, set: { store.send(.modelPicked($0)) })) {
            Text("Automatic").tag("")
            ForEach(store.catalogModels) { model in
              Text(model.displayTitle).tag(model.id)
            }
          }
          .accessibilityIdentifier("rho-model-picker")
        }
      }

      if let voices = store.catalog?.voices, !voices.isEmpty {
        Section("Voice") {
          Picker("Voice", selection: Binding(get: { store.pickedVoice }, set: { store.send(.voicePicked($0)) })) {
            Text("Server Default").tag("")
            ForEach(voices) { voice in
              Text(voice.displayTitle).tag(voice.id)
            }
          }
          .accessibilityIdentifier("rho-voice-picker")
        }
      }

      if let usage = store.usage, !usage.tiers.isEmpty {
        Section("Usage") {
          ForEach(usage.tiers, id: \.tier) { tier in
            LabeledContent(
              tier.tier.capitalized,
              value: tier.priceUSD.map { "\(Self.minutesText(tier.minutes)) · $\($0)" } ?? Self.minutesText(tier.minutes)
            )
          }
        }
      }
    }
    .navigationTitle("RHOBEAR Omni")
    .navigationBarTitleDisplayMode(.inline)
    .task { store.send(.onAppear) }
    .screenName("RHOBEAR Omni Settings")
  }

  private var tokenBinding: Binding<String> {
    Binding(
      get: { store.token ?? "" },
      set: { store.send(.tokenEdited($0)) }
    )
  }

  private static func minutesText(_ minutes: Double) -> String {
    "\(Int(minutes.rounded())) min"
  }
}
