import XCTest

/// The store pictures, on a real server with made-up chats. Black first.
@MainActor
final class StoreShotsTests: XCTestCase {
  private let app = XCUIApplication()
  private let env = ProcessInfo.processInfo.environment

  private func shot(_ name: String) {
    let folder = URL(fileURLWithPath: env["STORE_SHOTS"]!)
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    print("SHOT \(name)")
  }

  private func answerAlerts() {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    for label in ["Don’t Allow", "Not Now", "OK", "Allow"] where springboard.alerts.buttons[label].exists {
      springboard.alerts.buttons[label].tap()
    }
  }

  private func seen(_ element: XCUIElement, _ what: String, _ seconds: TimeInterval = 40) -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end {
      answerAlerts()
      if element.waitForExistence(timeout: 2) { return true }
    }
    shot("missing-\(what)")
    print("MISSING \(what)\n\(app.debugDescription)")
    XCTFail("no \(what)")
    return false
  }

  // XCTest calls controls under the tab view unhittable though they take taps.
  private func tap(_ element: XCUIElement) {
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    sleep(2)
  }

  private func row(_ title: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "drawer-session-row-", title)).firstMatch
  }

  // On a phone the list is under the chat; on a tablet it stands beside it.
  private func openList() {
    let open = app.buttons["Open chats"].firstMatch
    if app.frame.width < 600, !app.buttons["Close chat list"].exists, open.exists { tap(open) }
  }

  private func finish() {
    let stop = app.buttons["Stop"].firstMatch
    let end = Date(timeIntervalSinceNow: 120)
    while stop.exists, Date() < end { sleep(2) }
  }

  func testPictures() {
    continueAfterFailure = true
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    sleep(10)
    answerAlerts()
    let skip = app.buttons["Skip"].firstMatch
    if seen(skip, "skip") { tap(skip); sleep(4); answerAlerts() }
    shot("01-pair-with-your-computer")

    app.terminate()
    app.launchEnvironment = [
      "OPENCODE_LAB_SERVER_URL": env["STORE_SERVER"]!, "OPENCODE_PASSWORD": env["STORE_PASSWORD"]!,
      "OPENCODE_LAB_SERVER_NAME": "Studio Mac",
    ]
    app.launch()
    let open = app.buttons["Open chats"].firstMatch
    let end = Date(timeIntervalSinceNow: 60)
    while !open.exists, !row("Website").exists, Date() < end { answerAlerts(); sleep(2) }
    sleep(5)

    openList()
    guard seen(row("Roof"), "list") else { return }
    sleep(2)
    shot("02-your-chats")

    tap(row("Roof"))
    sleep(5)
    shot("03-a-real-answer")

    openList()
    if seen(row("Website"), "website-row") { tap(row("Website")) }
    sleep(5)
    shot("04-files-it-made")

    openList()
    let new = app.buttons["New Chat"].firstMatch
    guard seen(new, "new-chat") else { return }
    tap(new)
    sleep(4)
    shot("06-new-chat")

    let composer = app.textViews.firstMatch
    guard seen(composer, "composer") else { return }
    tap(composer)
    composer.typeText("Delete the old draft: run rm old-draft.txt")
    tap(app.buttons["Send message"].firstMatch)
    let yes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Yes, Once")).firstMatch
    guard seen(yes, "approval", 90) else { return }
    sleep(3)
    shot("05-you-say-yes")
    tap(yes)
    finish()
    sleep(4)
    shot("07-done")
  }
}
