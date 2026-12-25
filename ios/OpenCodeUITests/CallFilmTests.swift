import XCTest

/// The call as it is, step by step, the same in ours and in the project it comes from. Temporary: never merged.
@MainActor
final class CallFilmTests: SessionLabUITestCase {
  override var launchEnvironment: [String: String] {
    var environment = voiceDemo(super.launchEnvironment)
    environment["OPENCODE_LAB_VOICE_CONNECT_DELAY"] = "4"
    return environment
  }
  private var orb: XCUIElement { app.buttons["floating-call-orb"] }
  private func pic(_ name: String) { saveScreen(name, into: "call-film") }
  private func either(_ labels: String...) -> XCUIElement {
    for label in labels where button(label).exists { return button(label) }
    return button(labels[0])
  }

  func testNight() async throws { try await film("dark", "night") }
  func testDay() async throws { try await film("light", "day") }

  private func film(_ style: String, _ tag: String) async throws {
    try await start(mode: "markdown", launchArguments: interfaceStyleArguments(style))
    try await beat(2)
    pic("\(tag)-03-chat-before")
    startCallFromDrawer(closesDrawer: false)
    try await beat(0.5)
    pic("\(tag)-04-connecting")
    closeSessionDrawer()
    try await beat(5)
    pic("\(tag)-05-small-orb")
    orb.tap()
    try await beat(2.5)
    pic("\(tag)-06-card")
    let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62))
    from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)), withVelocity: .fast, thenHoldForDuration: 0)
    try await beat(2.5)
    pic("\(tag)-07-full")
    button("Mute").tap()
    try await beat(1.5)
    pic("\(tag)-08-full-muted")
    button("Minimize").tap()
    try await beat(2.5)
    pic("\(tag)-09-orb-muted")
    orb.tap()
    try await beat(2.5)
    pic("\(tag)-10-card-muted")
    button("Unmute").tap()
    try await beat(1.5)
    pic("\(tag)-11-card-again")
    button("End voice call").tap()
    try await beat(0.6)
    pic("\(tag)-12-ending")
    try await beat(3)
    pic("\(tag)-13-after-end")
    XCTAssertFalse(orb.exists, "The orb is gone when the call ends")
    let open = either("Open chats", "Open sessions")
    if open.exists { open.tap() }
    try await beat(2)
    let new = either("New Chat", "New Session")
    if new.exists { new.tap() }
    try await beat(3)
    pic("\(tag)-02-new-chat")
  }
}
