import Foundation

/// OpenRho's bundle identity: the one place reverse-DNS identifiers live.
/// Upstream `ai.opencode.mobilecode` identifiers are replaced, not reused, so
/// an OpenRho install never collides with an OpenCode install on one device.
///
/// `teamID` is empty until the RHOBEAR Apple Developer team exists; Keel reads
/// it through `OPENRHO_TEAM` for signing, and keychain access groups resolve
/// from the app's own entitlements at runtime on device builds.
nonisolated enum OpenRhoIdentity {
  /// The app's bundle identifier (`Project.swift` sets the same value).
  static let bundleID = "ai.rhobear.openrho"
  /// The shared App Group container (`AppGroup.swift` asserts it).
  static let appGroup = "group.ai.rhobear.openrho"
  /// Keychain services (the service names group by surface; access groups
  /// come from entitlements).
  static let keychainService = "ai.rhobear.openrho"
  static let controlsKeychainService = "ai.rhobear.openrho.controls"
  static let shareKeychainService = "ai.rhobear.openrho.share"
  static let notificationKeysService = "ai.rhobear.openrho.notification-keys"
  /// `os.Logger` / `OSSignposter` subsystem.
  static let logSubsystem = "ai.rhobear.openrho"

  /// URL schemes this app declares (`Info.plist`): OpenRho's own links.
  static let urlScheme = "openrho"
  static let urlSchemeAlt = "openrho-ios"
  /// Legacy schemes still *parsed* (never declared): pairing links printed by
  /// the server CLI predate OpenRho (`OpenCodePairingLink`).
  static let legacyURLSchemes: [String] = ["opencode", "opencode-ios"]

  /// The signed AppIdentifierPrefix injected into every target's Info.plist
  /// by `Project.swift`. Extensions therefore resolve the same runtime group
  /// as the app instead of relying on a simulator-only nil group.
  static var teamID: String {
    (Bundle.main.object(forInfoDictionaryKey: "OpenRhoTeamID") as? String ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The keychain access group for `service`, or nil when signing did not
  /// supply a team. Shared stores reject nil rather than silently becoming
  /// target-local. Tests can inject a prefix without changing the host bundle.
  static func accessGroup(_ service: String, teamID injectedTeamID: String? = nil) -> String? {
    var prefix = (injectedTeamID ?? teamID).trimmingCharacters(in: .whitespacesAndNewlines)
    // AppIdentifierPrefix is conventionally `TEAMID.`; the dot is a separator,
    // not part of the team ID, and must not become a doubled access-group dot.
    if prefix.hasSuffix(".") { prefix.removeLast() }
    return prefix.isEmpty ? nil : "\(prefix).\(service)"
  }

  static var controlsAccessGroup: String? { accessGroup(controlsKeychainService) }
  static var notificationKeysAccessGroup: String? { accessGroup(notificationKeysService) }
}
