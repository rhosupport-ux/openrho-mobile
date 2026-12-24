nonisolated extension WhatsNewShipped {
  static let notifications: WhatsNewEntry = .feature(
    id: "notifications", day: "2026-12-24", title: "Notifications from Your Computer", symbol: "bell.badge.fill", tint: .red,
    summary: "Your computer tells this phone when a session finishes, asks a question or needs permission, for every session it runs.",
    details: [
      "Settings › Notifications: choose what for. When it needs you, when it finished, when something went wrong.",
      "Your own Claude or Codex asks something on the computer? A tap opens its app.",
      "Update OpenRho on your computer to a build that sends them.",
      "Hide Words on the Lock Screen keeps the words off the banner.",
    ],
    example: "Turn on notifications, then run a session on your computer"
  )
}
