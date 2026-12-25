import XCTest

/// The language list on the real screen: the honest line under a language nobody has read, and the choice taking hold at once.
///
/// Needs `scripts/for-you-fixture.py` (port 4115) as the computer. Skips itself without it.
@MainActor
final class LanguagesUITests: FixtureUITestCase {
  override var serverURL: String { "http://127.0.0.1:4115" }

  private func press(_ element: XCUIElement, opens next: XCUIElement) async throws {
    for _ in 0..<3 where !next.exists {
      if element.exists { element.tapDrawn() }
      if next.waitForExistence(timeout: 6) { break }
    }
    XCTAssertTrue(next.exists, "\(element) opens \(next)")
    try await Task.sleep(for: .seconds(1))
  }

  /// Lists are lazy: a row isn't there until it scrolls in. Look from the top down, then from the bottom up.
  private func show(_ element: XCUIElement) {
    func isShown() -> Bool { element.exists && !element.frame.isEmpty && element.frame.minY > 120 && element.frame.maxY < app.frame.maxY - 100 }
    for _ in 0..<30 where !isShown() { app.swipeDown(velocity: .fast) }
    for _ in 0..<40 where !isShown() { app.swipeUp(velocity: .slow) }
    XCTAssertTrue(isShown(), element.description)
  }

  func testTheListSaysWhatIsMadeByAMachineAndTheChoiceTakesHold() async throws {
    continueAfterFailure = false
    var request = URLRequest(url: try XCTUnwrap(URL(string: "\(serverURL)/fixture/reset")), timeoutInterval: 5)
    request.httpMethod = "POST"
    do { _ = try await URLSession.shared.data(for: request) } catch { throw XCTSkip("Start scripts/for-you-fixture.py first") }
    launch(arguments: interfaceStyleArguments("light"))
    let openSessions = button("Open chats")
    XCTAssertTrue(openSessions.waitForExistence(timeout: 60))
    try await Task.sleep(for: .seconds(2))
    let settings = app.buttons["Settings"]
    try await press(openSessions, opens: settings)
    try await press(settings, opens: app.navigationBars["Settings"])
    saveScreen("lg-1-settings-english", into: "languages")
    let row = app.descendants(matching: .any)["settings-language"].firstMatch
    show(row)
    try await press(row, opens: app.navigationBars["Language"])
    saveScreen("lg-2-list", into: "languages")
    // Amharic: nobody who speaks it has read it, so the line is under it.
    let amharic = app.descendants(matching: .any)["language-am"].firstMatch
    show(amharic)
    XCTAssertTrue(text(containing: "Made by a machine").exists, "the honest line is under a language nobody has read")
    saveScreen("lg-3-amharic-line", into: "languages")
    let german = app.descendants(matching: .any)["language-de"].firstMatch
    show(german)
    german.tapDrawn()
    try await Task.sleep(for: .seconds(2))
    saveScreen("lg-4-german-list", into: "languages")
    XCTAssertTrue(app.navigationBars["Sprache"].exists || app.navigationBars.staticTexts["Sprache"].exists, "the title is German at once")
    app.navigationBars.buttons.element(boundBy: 0).tapDrawn()
    try await Task.sleep(for: .seconds(1))
    saveScreen("lg-5-settings-german", into: "languages")
    app.swipeUp(velocity: .slow)
    saveScreen("lg-6-settings-german-lower", into: "languages")
  }
}
