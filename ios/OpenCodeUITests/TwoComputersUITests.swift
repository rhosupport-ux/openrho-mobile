import XCTest

/// Two computers on the real screen: their chats in one list, a new chat's computer, At Work Now, a 3D part and
/// a maker that refused.
///
/// Needs `scripts/two-computers-fixture.py` (ports 4116 and 4117); skips itself without it.
@MainActor
final class TwoComputersUITests: FixtureUITestCase {
  override var serverURL: String { "http://127.0.0.1:4116" }

  override var launchEnvironment: [String: String] {
    super.launchEnvironment.merging([
      "OPENCODE_LAB_SERVER_NAME": "Shop Computer",
      "OPENCODE_LAB_EXTRA_SERVERS": "http://127.0.0.1:4117|Studio",
    ]) { $1 }
  }

  private let folder = "two-computers"

  private func openList(appearance: String = "light") async throws {
    continueAfterFailure = false
    let request = URLRequest(url: try XCTUnwrap(URL(string: "\(serverURL)/api/info")), timeoutInterval: 5)
    do { _ = try await URLSession.shared.data(for: request) } catch { throw XCTSkip("Start scripts/two-computers-fixture.py first") }
    launch(arguments: interfaceStyleArguments(appearance))
    let openSessions = button("Open sessions")
    XCTAssertTrue(openSessions.waitForExistence(timeout: 60))
    tap(openSessions)
    XCTAssertTrue(row("pawn").waitForExistence(timeout: 30))
  }

  private func row(_ chat: String) -> XCUIElement {
    app.descendants(matching: .any)["drawer-session-row-ses_shop_\(chat)"].firstMatch
  }

  private func settle(_ seconds: Double = 2) async throws {
    try await Task.sleep(for: .seconds(seconds))
  }

  func testTheListHoldsBothComputers() async throws {
    try await openList()
    XCTAssertTrue(row("hours").waitForExistence(timeout: 30), "the other computer's chats are in the list")
    try await settle()
    saveScreen("ph-L12-iphone-1-by-computer", into: folder)
  }

  func testTheListAtNight() async throws {
    try await openList(appearance: "dark")
    XCTAssertTrue(row("hours").waitForExistence(timeout: 30))
    try await settle()
    saveScreen("ph-L12-iphone-2-night", into: folder)
  }

  func testANewChatPicksItsComputer() async throws {
    try await openList()
    tap(button("New Chat"))
    let computer = app.descendants(matching: .any)["draft-computer-row"].firstMatch
    XCTAssertTrue(computer.waitForExistence(timeout: 20))
    try await settle()
    saveScreen("ph-L12-iphone-3-new-chat", into: folder)
    computer.tap()
    XCTAssertTrue(app.buttons["Studio"].firstMatch.waitForExistence(timeout: 10))
    try await settle(1)
    saveScreen("ph-L12-iphone-4-pick-computer", into: folder)
  }

  func testAtWorkNow() async throws {
    try await openList()
    tap(app.buttons["Settings"])
    let work = app.descendants(matching: .any)["settings-at-work-now"].firstMatch
    for _ in 0..<10 where !(work.exists && work.isHittable) { app.swipeUp(velocity: .slow) }
    XCTAssertTrue(work.exists && work.isHittable)
    work.tap()
    XCTAssertTrue(app.staticTexts["Mix the shop song"].waitForExistence(timeout: 20), "the other computer's running chat")
    XCTAssertTrue(app.staticTexts["Photos of the new shelf"].exists)
    try await settle()
    saveScreen("ph-L10-iphone-1-at-work-now", into: folder)
  }

  func testAPartOpens() async throws {
    try await openList()
    tap(row("pawn"))
    let link = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'pawn.stl'")).firstMatch
    XCTAssertTrue(link.waitForExistence(timeout: 20))
    try await settle()
    link.tap()
    XCTAssertTrue(app.descendants(matching: .any)["agent-file-stl"].waitForExistence(timeout: 30))
    try await settle(4)
    saveScreen("ph-120-iphone-1-pawn", into: folder)
  }

  func testWhoRefusedIsSaid() async throws {
    try await openList()
    tap(row("prices"))
    XCTAssertTrue(text(containing: "OpenAI").waitForExistence(timeout: 20), "the maker is named")
    try await settle()
    saveScreen("ph-L16-iphone-1-who-refused", into: folder)
  }
}
