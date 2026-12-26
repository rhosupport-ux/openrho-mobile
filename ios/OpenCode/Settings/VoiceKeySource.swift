// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import Foundation

/// Where the selected voice provider's credentials live: in this iPhone's
/// keychain for a specific provider, or on the OpenCode server that brokers
/// calls, as that provider's key or as the server's OpenCode Console connection.
nonisolated enum VoiceKeySource: Equatable, Sendable {
  case phone(VoiceProvider)
  case server(providerName: String)
  /// The server's OpenCode Console connection: OpenCode hosts the call and
  /// bills the connection's workspace.
  case openCode
  /// RHOBEAR Omni: the RHOBEAR account this iPhone is signed in with.
  case rhobear

  var rowTitle: String {
    switch self {
    case let .phone(provider): provider.keyRowTitle
    case .server, .openCode: "Key on Your Computer"
    case .rhobear: "RHOBEAR Account"
    }
  }

  /// Settings › Voice's footer: whose key, or which workspace, pays for calls.
  var footer: String {
    switch self {
    case let .phone(provider): "Calls use your own \(provider.name) key, kept on this iPhone."
    case let .server(providerName): "Calls use your computer’s \(providerName) key."
    case .openCode: "Calls are billed to the account your computer is signed in to."
    case .rhobear: "Calls use your RHOBEAR account."
    }
  }

  var isPhoneKey: Bool {
    if case .phone = self { return true }
    return false
  }
}

/// Status shown at a glance on the provider key row in Settings › Voice.
nonisolated enum VoiceKeyStatus: Equatable, Sendable {
  case missing
  case saved
  case checking
  case verified
  case invalid
  case onServer(providerName: String)

  var badgeTitle: String {
    switch self {
    case .missing: "Missing"
    case .saved, .invalid: "Saved"
    case .checking: "Checking…"
    case .verified: "Verified"
    case let .onServer(providerName): providerName
    }
  }
}
