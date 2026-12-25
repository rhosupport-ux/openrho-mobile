import Foundation

/// Which pushes are shown and which were cleared, so late or repeated
/// deliveries land in the order the server sent them. Keys are `<ref>:<id>`:
/// an id is unique only per server. Kept in the App Group's defaults, beside
/// `AppBadgeLedger`, for the app and the notification service extension.
nonisolated struct PushLedger: Codable, Equatable, Sendable {
  /// Key → the `time` of the message shown under it.
  var shown: [String: Int64] = [:]
  /// Key → the `time` of the latest clear for it.
  var cleared: [String: Int64] = [:]
  /// Key → when its entry was last written on this phone, for forgetting.
  var written: [String: Int64] = [:]

  /// The ledger after a message, and whether to show it.
  mutating func message(key: String, time: Int64, now: Int64) -> Bool {
    prune(now: now)
    if let clearedAt = cleared[key], clearedAt >= time { return false }
    if let shownAt = shown[key], shownAt > time { return false }
    shown[key] = time
    written[key] = now
    return true
  }

  /// The ledger after a clear, and whether to remove the notification.
  mutating func clear(key: String, time: Int64, now: Int64) -> Bool {
    prune(now: now)
    cleared[key] = max(time, cleared[key] ?? time)
    written[key] = now
    if let shownAt = shown[key], shownAt > time { return false }
    shown[key] = nil
    return true
  }

  private mutating func prune(now: Int64) {
    let stale = written.filter { now - $0.value > Self.keepMilliseconds }.map(\.key)
    guard !stale.isEmpty else { return }
    for key in stale {
      shown[key] = nil
      cleared[key] = nil
      written[key] = nil
    }
  }

  /// The contract asks for an hour; a day also covers a notification left in
  /// the shade.
  static let keepMilliseconds: Int64 = 24 * 60 * 60 * 1000
}

nonisolated extension PushLedger {
  static let key = "push-ledger"
  private static let lock = NSLock()

  static func load(from defaults: UserDefaults?) -> PushLedger? {
    guard let defaults, let data = defaults.data(forKey: key) else { return nil }
    return try? JSONDecoder().decode(PushLedger.self, from: data)
  }

  func save(to defaults: UserDefaults?) {
    guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
    defaults.set(data, forKey: Self.key)
  }

  /// Reads, changes and writes the ledger in one step, saving it when the
  /// change made a difference. Returns what the change answered.
  @discardableResult
  static func update(in defaults: UserDefaults?, _ change: (inout PushLedger) -> Bool) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    var ledger = load(from: defaults) ?? PushLedger()
    let before = ledger
    let result = change(&ledger)
    if ledger != before { ledger.save(to: defaults) }
    return result
  }

  /// The ledger's key for a message: an id is unique only per server.
  static func ledgerKey(ref: String, message: PushMessage) -> String {
    "\(ref):\(message.id ?? message.sessionID ?? message.type)"
  }
}
