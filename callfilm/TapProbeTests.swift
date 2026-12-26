import XCTest

/// Temporary: where taps in the open chat list land, and whether the call starts. Never merged.
@MainActor
final class TapProbeTests: SessionLabUITestCase {
  override var launchEnvironment: [String: String] { voiceDemo(super.launchEnvironment) }

  private func say(_ text: String) { print("PROBE \(text)") }
  private func state(_ name: String, _ element: XCUIElement) {
    guard element.exists else { return say("\(name) is not there") }
    say("\(name) enabled=\(element.isEnabled) hittable=\(element.isHittable) frame=\(element.frame)")
  }
  private func look(_ tag: String) {
    state("call", drawerCallButton)
    state("card", app.buttons["Close chat list"])
    state("row", firstDrawerRow)
    state("new chat", app.buttons["New Chat"])
    say("windows=\(app.windows.count) keyboard=\(app.keyboards.firstMatch.exists)")
    saveScreen(tag, into: "probe")
  }
  private func middle(_ element: XCUIElement) {
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
  }
  private var arguments: [String] { interfaceStyleArguments("dark") + ["-voice-mode-enabled", "<true/>"] }

  /// The list as it opens on launch, the way `connect` leaves it.
  func testCallFromTheFirstList() async throws {
    try await connect(mode: "markdown", waitFor: "Session rendering lab", launchArguments: arguments)
    continueAfterFailure = true
    try await beat(4)
    look("first-1-list")
    middle(drawerCallButton)
    try await beat(5)
    say("RESULT first list, call started=\(callOrb.exists)")
    saveScreen("first-2-after", into: "probe")
  }

  /// The list opened over a chat: what failed on 25 Dec.
  func testCallFromTheListOverAChat() async throws {
    try await start(mode: "markdown", launchArguments: arguments)
    continueAfterFailure = true
    try await beat(6)
    saveScreen("chat-1-chat", into: "probe")
    button("Open chats").tapDrawn(at: .centre)
    try await beat(5)
    look("chat-2-list")
    say(app.debugDescription)
    middle(drawerCallButton)
    try await beat(5)
    say("RESULT list over a chat, call started=\(callOrb.exists)")
    saveScreen("chat-3-after-call", into: "probe")
    guard !callOrb.exists else { return }
    app.buttons["Close chat list"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
    try await beat(5)
    say("RESULT card tap, list closed=\(button("Open chats").exists)")
    look("chat-4-after-card")
  }
}
