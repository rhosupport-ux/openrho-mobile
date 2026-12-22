// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import Foundation

/// The container the app shares with its extensions. Compiled into the app
/// and the share extension (`OpenCodeWidgets` has no App Group).
nonisolated enum AppGroup {
  static let identifier = OpenRhoIdentity.appGroup

  static var containerURL: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
  }
}
