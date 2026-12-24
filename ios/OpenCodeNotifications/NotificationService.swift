import Foundation
import UserNotifications

/// Decrypt locally before routing or counting a push. Failure stays generic.
final class NotificationService: UNNotificationServiceExtension {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private let lock = NSLock()
  private var handler: ((UNNotificationContent) -> Void)?
  private var fallback: UNNotificationContent?

  override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
    lock.lock()
    handler = contentHandler
    fallback = NotificationContent.content(request.content, verified: nil)
    lock.unlock()
    let verified = NotificationContent.verifiedPayload(in: request.content.userInfo)
    let content = NotificationContent.content(request.content, verified: verified)
    // A clear is delivered silently to the app, never here; if one arrives,
    // it is not a notification to show.
    guard let verified, verified.message.type != "clear" else {
      return complete(content, verified: nil)
    }
    let key = PushLedger.ledgerKey(ref: verified.ref, message: verified.message)
    let shows = PushLedger.update(in: AppBadgeLedger.groupDefaults) {
      $0.message(key: key, time: verified.message.time, now: Self.now)
    }
    // Apple doesn't let an extension swallow an alert: a message that is older
    // than its clear stays, without a sound or the old question. The timeout
    // fallback says the same, in case the extension runs out of time.
    guard shows else {
      lock.lock()
      fallback = fallback.map(Self.alreadyAnswered)
      lock.unlock()
      return complete(Self.alreadyAnswered(content), verified: nil)
    }
    Self.removeOlder(than: verified) { [weak self] in
      self?.complete(content, verified: verified)
    }
  }

  override func serviceExtensionTimeWillExpire() {
    complete(nil, verified: nil)
  }

  private func complete(_ decrypted: UNNotificationContent?, verified: NotificationContent.Verified?) {
    lock.lock()
    guard let handler, let fallback else {
      lock.unlock()
      return
    }
    self.handler = nil
    self.fallback = nil
    let content = decrypted.map { Self.badged($0, verified: verified) } ?? fallback
    lock.unlock()
    handler(content)
  }

  /// The push with the badge the app left for its session, when it counts
  /// one (`AppBadgeLedger`).
  private static func badged(_ content: UNNotificationContent, verified: NotificationContent.Verified?) -> UNNotificationContent {
    guard let verified, let sessionID = verified.message.sessionID,
          var ledger = AppBadgeLedger.load(),
          let badge = ledger.badge(afterPushFor: sessionID, ref: verified.ref),
          let mutable = content.mutableCopy() as? UNMutableNotificationContent else { return content }
    ledger.save()
    mutable.badge = NSNumber(value: badge)
    return mutable
  }

  private static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

  private static func alreadyAnswered(_ content: UNNotificationContent) -> UNNotificationContent {
    guard let mutable = content.mutableCopy() as? UNMutableNotificationContent else { return content }
    mutable.body = PushShown.alreadyAnswered
    mutable.sound = nil
    mutable.interruptionLevel = .passive
    return mutable
  }

  /// A later message under the same id replaces the one Notification Center
  /// still holds, which a service extension can only do by removing it.
  private static func removeOlder(than verified: NotificationContent.Verified, then finish: @escaping () -> Void) {
    guard let id = verified.message.id,
          let key = try? NotificationKeyStore.live.sharedKey(ref: verified.ref) else { return finish() }
    let center = UNUserNotificationCenter.current()
    center.getDeliveredNotifications { notifications in
      let identifiers = notifications.compactMap { notification -> String? in
        guard let envelope = NotificationContent.Envelope(notification.request.content.userInfo),
              envelope.ref == verified.ref,
              let older = try? NotificationCrypto.open(box: envelope.box, ref: envelope.ref, key: key),
              older.id == id,
              older.time <= verified.message.time else { return nil }
        return notification.request.identifier
      }
      if !identifiers.isEmpty {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
      }
      finish()
    }
  }
}
