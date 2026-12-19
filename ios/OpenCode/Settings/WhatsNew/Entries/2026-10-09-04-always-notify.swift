// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
nonisolated extension WhatsNewShipped {
  static let alwaysNotify: WhatsNewEntry = .feature(id: "always-notify", day: "2026-10-09", title: "Notify When Done", symbol: "bell.badge", tint: .red, summary: "Not available in OpenRho yet: OpenRho runs no notification relay. Get a notification when a session you started here finishes, with a short summary of what happened.", details: ["Turn on Always Notify in a session’s sheet to hear about every reply, even ones started on your computer.", "Tap a notification to open its session.",], example: "Send a message, then lock your phone")
}
