import CryptoKit
import Foundation
import UserNotifications

/// Reconstruct from authenticated fields only, never from clear routing siblings.
nonisolated enum NotificationContent {
  struct Verified: Sendable {
    var ref: String
    var box: String
    var message: PushMessage
  }

  /// The v2 fields as they arrived, not yet authenticated.
  struct Envelope: Equatable, Sendable {
    var ref: String
    var box: String

    init?(_ userInfo: [AnyHashable: Any]) {
      guard let envelope = userInfo["opencode"] as? [String: Any],
            let version = envelope["v"] as? Int, version == 2,
            let ref = envelope["ref"] as? String,
            let box = envelope["box"] as? String else { return nil }
      self.ref = ref
      self.box = box
    }
  }

  static func placeholder(_ original: UNNotificationContent) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = PushShown.placeholderTitle
    content.body = PushShown.placeholderBody
    content.sound = original.sound
    return content
  }

  /// Used again by the app at presentation/tap time, even if the NSE was skipped.
  static func verifiedPayload(
    in userInfo: [AnyHashable: Any],
    sharedKey: (String) throws -> SymmetricKey = { try NotificationKeyStore.live.sharedKey(ref: $0) }
  ) -> Verified? {
    Envelope(userInfo).flatMap { verify($0, sharedKey: sharedKey) }
  }

  static func verify(
    _ envelope: Envelope,
    sharedKey: (String) throws -> SymmetricKey = { try NotificationKeyStore.live.sharedKey(ref: $0) }
  ) -> Verified? {
    guard let message = try? NotificationCrypto.open(box: envelope.box, ref: envelope.ref, key: sharedKey(envelope.ref))
    else { return nil }
    return Verified(ref: envelope.ref, box: envelope.box, message: message)
  }

  /// The session `content(_:verified:)` wrote into the thread after verifying,
  /// read without the keychain. Only for clearing delivered notifications:
  /// presentation and taps still authenticate the box.
  static func threadSessionID(of content: UNNotificationContent) -> String? {
    guard let envelope = Envelope(content.userInfo) else { return nil }
    let prefix = "\(envelope.ref):"
    guard content.threadIdentifier.hasPrefix(prefix) else { return nil }
    let sessionID = String(content.threadIdentifier.dropFirst(prefix.count))
    return NotificationCrypto.isValid(sessionID: sessionID) ? sessionID : nil
  }

  /// "Hide Words on the Lock Screen", kept where the extension that writes the notification reads it.
  static let hidesWordsKey = "notifications.hidesWords"
  static var hidesWords: Bool {
    guard AppGroup.containerURL != nil else { return false }
    return UserDefaults(suiteName: AppGroup.identifier)?.bool(forKey: hidesWordsKey) ?? false
  }

  static func content(
    _ original: UNNotificationContent, verified: Verified?, hidesWords: Bool = hidesWords
  ) -> UNMutableNotificationContent {
    let content = placeholder(original)
    // Keep the encrypted envelope so the app authenticates independently on tap.
    // No clear siblings (including the separate local-share router) survive.
    if let envelope = original.userInfo["opencode"] as? [String: Any] {
      content.userInfo = ["opencode": envelope.filter { ["v", "ref", "box"].contains($0.key) }]
    }
    guard let verified, let shown = PushShown.from(verified.message) else { return content }
    if hidesWords {
      content.title = PushShown.placeholderTitle
      content.body = shown.hiddenBody
    } else {
      content.title = shown.title
      content.body = shown.body
    }
    content.userInfo = ["opencode": ["v": 2, "ref": verified.ref, "box": verified.box]]
    if let sessionID = verified.message.sessionID {
      content.threadIdentifier = "\(verified.ref):\(sessionID)"
    } else {
      content.threadIdentifier = verified.ref
    }
    return content
  }
}
