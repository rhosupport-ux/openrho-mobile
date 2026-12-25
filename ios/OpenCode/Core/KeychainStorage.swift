import Foundation
import OSLog
import Security
import Synchronization

/// Either the real keychain (identified by its service name) or an in-memory
/// dictionary for tests, so a test run can never read or clobber real secrets.
nonisolated struct KeychainStorage: Hashable, Sendable {
  private let identity: String
  private let accessGroup: String?
  private let thisDeviceOnly: Bool
  private let memory: Memory?

  static func live(
    service: String,
    accessGroup: String? = nil,
    thisDeviceOnly: Bool = false
  ) -> Self {
    Self(identity: service, accessGroup: accessGroup, thisDeviceOnly: thisDeviceOnly, memory: nil)
  }

  static func deviceOnly(service: String, accessGroup: String?) -> Self {
    live(service: service, accessGroup: accessGroup, thisDeviceOnly: true)
  }

  nonisolated enum Error: Swift.Error, Equatable {
    case readFailed(OSStatus)
    case writeFailed
  }

  static func inMemory(beforeWrite: (@Sendable () throws -> Void)? = nil) -> Self {
    Self(
      identity: "in-memory-\(UUID().uuidString)", accessGroup: nil, thisDeviceOnly: false,
      memory: Memory(beforeWrite: beforeWrite)
    )
  }

  func data(for key: String) -> Data? { try? read(for: key) }

  func read(for key: String) throws -> Data? {
    if let memory { return memory[key] }
    var query = baseQuery(key)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess else { throw Error.readFailed(status) }
    return result as? Data
  }

  func set(_ data: Data, for key: String) {
    do {
      try write(data, for: key)
    } catch {
      // os.Logger, not AppLog: the share and widget extensions compile this file without AppLog.
      Logger(subsystem: OpenRhoIdentity.logSubsystem, category: "network").error("Keychain write failed")
    }
  }

  func write(_ data: Data, for key: String) throws {
    if let memory {
      try memory.write(data, for: key)
      return
    }
    // Update in place so a failed write never loses the stored credential.
    let update = [kSecValueData as String: data, kSecAttrAccessible as String: accessibility(key)] as CFDictionary
    let status = SecItemUpdate(baseQuery(key) as CFDictionary, update)
    if status == errSecSuccess { return }
    guard status == errSecItemNotFound else { throw Error.writeFailed }
    var attributes = baseQuery(key)
    attributes[kSecValueData as String] = data
    attributes[kSecAttrAccessible as String] = accessibility(key)
    guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { throw Error.writeFailed }
  }

  /// Keys that belong to this iPhone alone: a backup never brings them to
  /// another one. The key door's own key, a sign-in, the Hugging Face key and
  /// the key for ssh.
  static let staysOnThisDevice: Set = ["key-door", "rhobear-account", "rhobear-pending-sign-in", "huggingface-api-key", "terminals-phone-key"]

  func isThisDeviceOnly(_ key: String) -> Bool { thisDeviceOnly || Self.staysOnThisDevice.contains(key) }

  private func accessibility(_ key: String) -> CFString {
    isThisDeviceOnly(key) ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly : kSecAttrAccessibleAfterFirstUnlock
  }

  /// Marks the items an earlier version saved without it. The values stay as they are.
  func keepOnThisDevice() {
    guard memory == nil else { return }
    for key in Self.staysOnThisDevice {
      SecItemUpdate(baseQuery(key) as CFDictionary, [kSecAttrAccessible as String: accessibility(key)] as CFDictionary)
    }
  }

  /// The items the App Store build copies from a TestFlight install: the
  /// servers, and the callbacks their notifications arrive through.
  static let carriedFromTestFlight = ["saved-server", "saved-servers", "session-notification-callbacks"]

  /// Copies each of `keys` this store lacks from `other`. What this store
  /// already holds stays, and `other` is left as it was.
  func adopt(_ keys: [String], from other: Self) {
    for key in keys where data(for: key) == nil {
      if let data = other.data(for: key) { set(data, for: key) }
    }
  }

  func remove(_ key: String) {
    if let memory {
      memory[key] = nil
      return
    }
    SecItemDelete(baseQuery(key) as CFDictionary)
  }

  private func baseQuery(_ key: String) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: identity,
      kSecAttrAccount as String: key,
    ]
    if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
    return query
  }

  static func == (lhs: Self, rhs: Self) -> Bool { lhs.identity == rhs.identity }

  func hash(into hasher: inout Hasher) { hasher.combine(identity) }

  final class Memory: Sendable {
    nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
    private let storage = Mutex<[String: Data]>([:])
    private let beforeWrite: (@Sendable () throws -> Void)?

    init(beforeWrite: (@Sendable () throws -> Void)? = nil) {
      self.beforeWrite = beforeWrite
    }

    subscript(key: String) -> Data? {
      get { storage.withLock { $0[key] } }
      set { storage.withLock { $0[key] = newValue } }
    }

    func write(_ data: Data, for key: String) throws {
      try beforeWrite?()
      storage.withLock { $0[key] = data }
    }
  }
}
