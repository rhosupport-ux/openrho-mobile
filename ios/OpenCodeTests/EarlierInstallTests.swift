import Foundation
import Security
import Synchronization
import Testing
@testable import OpenCode

/// Deleting the app deletes its secrets too: the first start after an install takes out what the last one left.
struct EarlierInstallTests {
  private final class Removals: Sendable {
    nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }

    func keychain(read: OSStatus = errSecSuccess, remove: OSStatus = errSecSuccess) -> EarlierInstall.Keychain {
      EarlierInstall.Keychain(
        read: { read },
        removeAll: {
          self.count.withLock { $0 += 1 }
          return remove
        }
      )
    }
  }

  private func settings(_ name: String = #function) throws -> UserDefaults {
    let defaults = try #require(UserDefaults(suiteName: "earlier-install-\(name)"))
    defaults.removePersistentDomain(forName: "earlier-install-\(name)")
    return defaults
  }

  @Test func theFirstStartAfterAnInstallRemovesWhatTheLastOneLeft() throws {
    let removals = Removals()
    #expect(EarlierInstall.forgetSecrets(defaults: try settings(), keychain: removals.keychain()))
    #expect(removals.value == 1)
  }

  /// An update, or any later start, keeps everything.
  @Test(arguments: [InstallHistory.key] + InstallHistory.legacyMarkers)
  func anInstallThatHasRunBeforeKeepsItsSecrets(record: String) throws {
    let removals = Removals(), defaults = try settings("kept-\(record)")
    defaults.set("paired", forKey: record)
    #expect(!EarlierInstall.forgetSecrets(defaults: defaults, keychain: removals.keychain()))
    #expect(removals.value == 0)
    defaults.removePersistentDomain(forName: "earlier-install-kept-\(record)")
  }

  /// The settings can't be read before the first unlock, and look like a new install's.
  @Test func beforeTheFirstUnlockNothingIsRemoved() throws {
    let removals = Removals()
    #expect(!EarlierInstall.forgetSecrets(defaults: try settings(), keychain: removals.keychain(read: errSecInteractionNotAllowed)))
    #expect(removals.value == 0)
  }

  @Test func withNothingLeftThereIsNothingToRemove() throws {
    let removals = Removals()
    #expect(!EarlierInstall.forgetSecrets(defaults: try settings(), keychain: removals.keychain(read: errSecItemNotFound)))
    #expect(removals.value == 0)
  }

  @Test func aFailedRemovalIsNotReportedAsDone() throws {
    #expect(!EarlierInstall.forgetSecrets(defaults: try settings(), keychain: Removals().keychain(remove: errSecInteractionNotAllowed)))
  }
}
