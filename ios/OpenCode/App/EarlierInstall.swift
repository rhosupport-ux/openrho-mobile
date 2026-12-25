import Foundation
import Security

/// Deleting the app takes its files and settings, but iOS leaves its keychain items behind: the
/// next install would find the mail password, the sign-in and the saved computers of the one that
/// was deleted. The first start after an install takes them out.
nonisolated enum EarlierInstall {
  /// What this iPhone keeps under the app's name, across installs.
  struct Keychain: Sendable {
    /// The status of reading any one item.
    var read: @Sendable () -> OSStatus
    var removeAll: @Sendable () -> OSStatus

    static let live = Self(
      read: {
        var item: CFTypeRef?
        return SecItemCopyMatching(
          [kSecClass: kSecClassGenericPassword, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne] as CFDictionary, &item
        )
      },
      // No service and no access group: every generic password of the app and its extensions.
      removeAll: { SecItemDelete([kSecClass: kSecClassGenericPassword] as CFDictionary) }
    )
  }

  /// Call it before anything reads the keychain. True when an earlier install's items went.
  ///
  /// Every start since the first build records its install in the settings
  /// (`recordInstallHistory`), so settings without that record are a new install's. After a restart
  /// and before the first unlock the settings look empty too: the keychain can't be read then, and
  /// nothing is removed.
  @discardableResult
  static func forgetSecrets(defaults: UserDefaults = .standard, keychain: Keychain = .live) -> Bool {
    guard !InstallHistory.isRecorded(in: defaults), keychain.read() == errSecSuccess else { return false }
    let status = keychain.removeAll()
    guard status == errSecSuccess else {
      AppLog.app.error("Couldn’t remove an earlier install’s keychain items: \(status)")
      return false
    }
    AppLog.app.notice("Removed an earlier install’s keychain items")
    return true
  }
}
