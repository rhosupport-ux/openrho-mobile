import XCTest

/// Models on this iPhone on the real screen, with a real model from its real address.
///
/// Needs `scripts/for-you-fixture.py` (port 4115) as the computer, and the internet: it downloads half a
/// gigabyte. Skips itself without the computer.
@MainActor
final class PhoneModelsUITests: FixtureUITestCase {
  override var serverURL: String { "http://127.0.0.1:4115" }

  private func openPage(appearance: String = "light") async throws {
    continueAfterFailure = false
    var request = URLRequest(url: try XCTUnwrap(URL(string: "\(serverURL)/fixture/reset")), timeoutInterval: 5)
    request.httpMethod = "POST"
    do { _ = try await URLSession.shared.data(for: request) } catch { throw XCTSkip("Start scripts/for-you-fixture.py first") }
    launch(arguments: interfaceStyleArguments(appearance))
    let openSessions = button("Open chats")
    XCTAssertTrue(openSessions.waitForExistence(timeout: 60))
    try await Task.sleep(for: .seconds(2))
    let settings = app.buttons["Settings"], models = app.descendants(matching: .any)["settings-phone-models"].firstMatch
    try await press(openSessions, opens: settings)
    try await press(settings, opens: app.navigationBars["Settings"])
    show(models)
    try await press(models, opens: app.navigationBars["Models on this iPhone"])
  }

  /// Taps where the control is drawn: XCTest calls some of them unhittable though they take taps (see `connect`).
  /// A tap on a list that still glides is lost, so it may take a second one.
  private func press(_ element: XCUIElement, opens next: XCUIElement) async throws {
    for _ in 0..<3 where !next.exists {
      if element.exists { element.tapDrawn() }
      if next.waitForExistence(timeout: 6) { break }
    }
    if !next.exists { saveScreen("ph-stuck", into: "phone-models") }
    XCTAssertTrue(next.exists, "\(element) opens \(next)")
    try await Task.sleep(for: .seconds(1))
  }

  /// Drawn whole between the page's title and the tabs.
  private func isShown(_ element: XCUIElement) -> Bool {
    element.exists && !element.frame.isEmpty && element.frame.minY > 120 && element.frame.maxY < app.frame.maxY - 100
  }

  /// Lists are lazy: a row below the fold isn’t there until it scrolls in.
  private func show(_ element: XCUIElement) {
    for _ in 0..<14 where !isShown(element) { app.swipeUp(velocity: .slow) }
    XCTAssertTrue(isShown(element), element.description)
  }

  func testAModelIsDownloadedAndAnswersInOurChat() async throws {
    try await openPage()
    XCTAssertTrue(text(containing: "Runs well").waitForExistence(timeout: 20))
    try await Task.sleep(for: .seconds(1))
    saveScreen("ph-L1-iphone-1-page", into: "phone-models")

    let download = app.buttons["Download Qwen3.5 0.8B"]
    show(download)
    download.tap()
    XCTAssertTrue(app.buttons["Pause Qwen3.5 0.8B"].waitForExistence(timeout: 60))
    try await Task.sleep(for: .seconds(3))
    saveScreen("ph-L1-iphone-2-downloading", into: "phone-models")
    let ready = app.buttons["Delete Qwen3.5 0.8B"]
    XCTAssertTrue(ready.waitForExistence(timeout: 900), "downloaded and checked")
    let use = app.buttons["Use Qwen3.5 0.8B"]
    if use.exists { use.tap() }
    for _ in 0..<8 { app.swipeDown(velocity: .fast) }
    saveScreen("ph-L1-iphone-3-ready", into: "phone-models")

    app.navigationBars.buttons.firstMatch.tap()
    let phone = app.buttons["settings-server-This iPhone"]
    for _ in 0..<8 where !(phone.exists && phone.isHittable) { app.swipeDown(velocity: .slow) }
    XCTAssertTrue(phone.waitForExistence(timeout: 10), "the iPhone stands in the list of computers")
    phone.tap()
    if app.navigationBars["Settings"].waitForExistence(timeout: 2) { tap(settingsBackButton) }
    let new = button("New Chat")
    if new.waitForExistence(timeout: 10), new.isHittable { new.tap() }

    let field = app.textViews.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 20))
    field.tap()
    field.typeText("What is the capital of France? One word.")
    tap(button("Send"))
    XCTAssertTrue(text(containing: "Paris").waitForExistence(timeout: 180), "the model on the phone answers")
    try await Task.sleep(for: .seconds(1))
    saveScreen("ph-L1-iphone-4-answer", into: "phone-models")
  }

  func testTheMailPageSaysWhatIsWrong() async throws {
    try await openPage()
    let mail = app.descendants(matching: .any)["models-mail"].firstMatch
    show(mail)
    let address = app.textFields["mail-address"]
    try await press(mail, opens: address)
    try await Task.sleep(for: .seconds(1))
    saveScreen("ph-L8-iphone-1-mail", into: "phone-models")
    address.tapDrawn()
    address.typeText("ann@gmail.com")
    XCTAssertTrue(app.links["How to Make One at Gmail"].waitForExistence(timeout: 5) || app.buttons["How to Make One at Gmail"].exists)
    saveScreen("ph-L8-iphone-2-gmail", into: "phone-models")
    address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9) + "rho.example")
    let server = app.textFields["mail-server"]
    XCTAssertTrue(server.waitForExistence(timeout: 5), "a company we don’t know is asked for its server")
    server.tapDrawn()
    // Nobody has this name, so no password leaves the iPhone.
    server.typeText("mail.rho.invalid")
    let password = app.secureTextFields["mail-password"]
    password.tapDrawn()
    password.typeText("made up\n")
    XCTAssertTrue(app.descendants(matching: .any)["mail-problem"].waitForExistence(timeout: 60))
    saveScreen("ph-L8-iphone-3-problem", into: "phone-models")
    XCTAssertEqual(address.value as? String, "ann@rho.example", "what was typed stays")
  }

  func testTheConnectorsPageSaysWhatIsWrong() async throws {
    try await openPage(appearance: "dark")
    let connectors = app.descendants(matching: .any)["models-connectors"].firstMatch
    show(connectors)
    try await press(connectors, opens: app.buttons["connectors-ours"])
    try await Task.sleep(for: .seconds(1))
    saveScreen("ph-L6-iphone-1-connectors", into: "phone-models")
    let address = app.textFields["connectors-address"]
    address.tap()
    // The computer of this test answers, but it is no connector.
    address.typeText("\(serverURL)/mcp\n")
    XCTAssertTrue(app.descendants(matching: .any)["connectors-problem"].waitForExistence(timeout: 60))
    saveScreen("ph-L6-iphone-2-problem", into: "phone-models")
    XCTAssertEqual(address.value as? String, "\(serverURL)/mcp", "what was typed stays")
  }
}
