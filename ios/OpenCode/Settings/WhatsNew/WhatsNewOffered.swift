// Not in WhatsNewEntries.swift: the picture tests compile that file without the app.
extension WhatsNewEntry {
  /// What this build tells: never of a thing it was built without.
  static var offered: [WhatsNewEntry] {
    offered(notifications: SessionNotifications.isAvailable, plans: StorePlansClient.liveValue.isOn)
  }

  static func offered(notifications: Bool, plans: Bool) -> [WhatsNewEntry] {
    all.filter { ($0.id != "notifications" || notifications) && ($0.id != "your-plan" || plans) }
  }
}
