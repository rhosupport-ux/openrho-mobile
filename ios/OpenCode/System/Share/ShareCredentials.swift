// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json and provenance/ledger.json.
import Foundation

/// What the share sheet needs to send on its own: the server it offers
/// sessions on (address, password, custom headers). The app writes it to a
/// keychain item in the App Group's access group whenever it publishes the share
/// sheet's sessions (`ShareTargets`), and removes it with the server.
nonisolated struct ShareCredentials: Codable, Equatable, Sendable {
  // v1 carried a plaintext-capable push callback; the server credentials still work.
  static let currentVersion = 2

  var version = Self.currentVersion
  /// `OpenCodeServer.persistenceID`; matches `ShareTargets.serverID`.
  var serverID: String
  var server: OpenCodeServer

  init(server: OpenCodeServer) {
    serverID = server.persistenceID
    self.server = server
  }
}

/// The shared keychain item, or an in-memory stand-in for tests.
nonisolated struct ShareCredentialStore: Sendable {
  var load: @Sendable () -> ShareCredentials?
  var save: @Sendable (ShareCredentials) -> Void
  var remove: @Sendable () -> Void

  /// The App Group ID doubles as a keychain access group on iOS, so the app
  /// and the share extension both reach this one item and nothing else does.
  static let live = Self.keychain(service: OpenRhoIdentity.shareKeychainService, accessGroup: AppGroup.identifier)

  static func keychain(service: String, accessGroup: String?) -> Self {
    backed(by: .deviceOnly(service: service, accessGroup: accessGroup))
  }

  static func inMemory() -> Self {
    backed(by: .inMemory())
  }

  /// Internal so a test can seed what an earlier install saved.
  static func backed(by store: KeychainStorage) -> Self {
    Self(
      load: {
        guard let data = store.data(for: "server"),
              var credentials = try? JSONDecoder().decode(ShareCredentials.self, from: data) else { return nil }
        // An earlier install's saved item carries a callback this build doesn't send.
        if credentials.version == 1 { credentials.version = ShareCredentials.currentVersion }
        return credentials.version == ShareCredentials.currentVersion ? credentials : nil
      },
      save: { credentials in
        guard let data = try? JSONEncoder().encode(credentials) else { return }
        store.set(data, for: "server")
      },
      remove: { store.remove("server") }
    )
  }
}
