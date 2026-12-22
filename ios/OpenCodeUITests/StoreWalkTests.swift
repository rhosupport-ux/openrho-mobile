import XCTest

/// The App Review notes, step by step, against the real review server, with the store pictures on the way.
@MainActor
final class StoreWalkTests: XCTestCase {
  private let app = XCUIApplication()
  private let env = ProcessInfo.processInfo.environment

  private func shot(_ name: String) {
    let folder = URL(fileURLWithPath: env["STORE_SHOTS"]!)
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    print("SHOT \(name)")
  }

  private func answerAlerts() {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    for label in ["Allow", "OK", "Not Now", "Don’t Allow"] where springboard.alerts.buttons[label].exists {
      springboard.alerts.buttons[label].tap()
    }
  }

  private func need(_ element: XCUIElement, _ what: String, _ seconds: TimeInterval = 120) throws {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      answerAlerts()
      if element.waitForExistence(timeout: 2) { return }
    }
    shot("missing-\(what)")
    print("MISSING \(what)\n\(app.debugDescription)")
    throw NSError(domain: "store-walk", code: 1, userInfo: [NSLocalizedDescriptionKey: "no \(what)"])
  }

  private func pair() throws {
    try need(app.buttons["Add Server Manually"], "add-manually")
    sleep(6)
    shot("01-pair-with-your-server")

    app.buttons["Add Server Manually"].tap()
    let link = app.textFields["Pairing link"]
    try need(link, "link-field")
    link.tap()
    link.typeText(env["STORE_SERVER"]!)
    app.buttons["Connect"].firstMatch.tap()

    let password = app.secureTextFields["Password"]
    try need(password, "password-field")
    password.tap()
    password.typeText(env["STORE_PASSWORD"]! + "\n")
  }

  func testReviewNotes() throws {
    continueAfterFailure = true
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()

    // A second try starts paired: the keychain outlives an uninstall.
    let add = app.buttons["Add Server Manually"], home = app.textViews.firstMatch
    let end0 = Date(timeIntervalSinceNow: 180)
    while !add.exists, !home.exists, Date() < end0 { answerAlerts(); sleep(1) }
    if !home.exists { try pair() }

    let sessions = app.buttons["Open sessions"]
    // An iPad keeps the list open at the side, so it has no such button: the message box is home on both.
    try need(app.textViews.firstMatch, "home", 180)
    sleep(4)
    answerAlerts()
    print("WALK connected")
    shot("02-new-session")

    if sessions.exists, sessions.isHittable { sessions.tap() }
    let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "drawer-session-row", env["STORE_SESSION"]!)).firstMatch
    try need(row, "session-row")
    sleep(2)
    shot("03-sessions")
    row.tap()
    sleep(12)
    shot("04-real-reply")

    if sessions.exists, sessions.isHittable { sessions.tap(); sleep(3) }
    let new = app.buttons["New Session"].firstMatch
    try need(new, "new-session")
    new.tap()
    sleep(3)
    let composer = app.textViews.firstMatch
    try need(composer, "composer")
    composer.tap()
    composer.typeText(env["STORE_MESSAGE"]!)
    app.buttons["Send message"].firstMatch.tap()
    sleep(4)
    shot("05-working")
    let stop = app.buttons["Stop"].firstMatch
    let end = Date(timeIntervalSinceNow: 120)
    while stop.exists, Date() < end { sleep(2) }
    sleep(4)
    XCTAssertFalse(stop.exists, "the reply never finished")
    print("WALK replied")
    shot("06-first-message")
  }
}
