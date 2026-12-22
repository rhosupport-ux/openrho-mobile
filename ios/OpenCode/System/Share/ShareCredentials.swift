// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json and provenance/ledger.json.
import Foundation

/// What the share sheet needs to send on its own: the server it offers
/// sessions on (address, password, custom headers) and the relay callback
/// that tells this phone when the run ends. The app writes it to a keychain
/// item in the App Group's access group whenever it publishes the share
/// sheet's sessions (`ShareTargets`), and removes it with the server.
nonisolated struct ShareCredentials: Codable, Equatable, Sendable {
  // v1 retained a plaintext-capable push callback. The server credentials still work.
  static let currentVersion = 2
  /// OpenRho runs no notification relay, so no relay callback is kept or sent from the share
  /// sheet, including one an earlier install saved (Project.swift NOTIFY_RELAY_URL).
  static let keepsRelayCallbacks = false

  var version = Self.currentVersion
  /// `OpenCodeServer.persistenceID`; matches `ShareTargets.serverID`.
  var serverID: String
  var server: OpenCodeServer
  /// The notify relay's callback for this server, when notifications are on:
  /// a send from the share sheet asks for the same "done" push as the app's.
  var callbackURL: URL?

  init(server: OpenCodeServer, callbackURL: URL? = nil) {
    serverID = server.persistenceID
    self.server = server
    self.callbackURL = callbackURL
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
        if credentials.version == 1 {
          credentials.callbackURL = nil
          credentials.version = ShareCredentials.currentVersion
        }
        if !ShareCredentials.keepsRelayCallbacks { credentials.callbackURL = nil }
        return credentials.version == ShareCredentials.currentVersion ? credentials : nil
      },
      save: { credentials in
        var credentials = credentials
        if !ShareCredentials.keepsRelayCallbacks { credentials.callbackURL = nil }
        guard let data = try? JSONEncoder().encode(credentials) else { return }
        store.set(data, for: "server")
      },
      remove: { store.remove("server") }
    )
  }
}
