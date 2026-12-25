import CryptoKit
import Foundation
import NIOSSH

/// This iPhone's own key for servers. The Secure Enclave makes it and never gives it out; what the keychain holds
/// is of use to this iPhone alone. Android: PhoneKey.kt.
nonisolated enum PhoneKey {
  static let keychainKey = "terminals-phone-key"

  private nonisolated struct Kept: Codable {
    var isInEnclave: Bool
    var data: Data
  }

  static func load(from keychain: KeychainStorage) throws -> NIOSSHPrivateKey {
    if let kept = try keychain.read(for: keychainKey).flatMap({ try? JSONDecoder().decode(Kept.self, from: $0) }) {
      if kept.isInEnclave { return try NIOSSHPrivateKey(secureEnclaveP256Key: SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: kept.data)) }
      return try NIOSSHPrivateKey(p256Key: P256.Signing.PrivateKey(rawRepresentation: kept.data))
    }
    let key: NIOSSHPrivateKey
    let kept: Kept
    if SecureEnclave.isAvailable {
      // Usable after the first unlock, so a line that broke comes back by itself.
      guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil) else {
        throw CocoaError(.featureUnsupported)
      }
      let made = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
      key = NIOSSHPrivateKey(secureEnclaveP256Key: made)
      kept = Kept(isInEnclave: true, data: made.dataRepresentation)
    } else {
      let made = P256.Signing.PrivateKey()
      key = NIOSSHPrivateKey(p256Key: made)
      kept = Kept(isInEnclave: false, data: made.rawRepresentation)
    }
    try keychain.write(JSONEncoder().encode(kept), for: keychainKey)
    return key
  }

  /// The one line a server needs (`authorized_keys`).
  static func line(_ key: NIOSSHPrivateKey) -> String { "\(String(openSSHPublicKey: key.publicKey)) openrho-iphone" }
}
