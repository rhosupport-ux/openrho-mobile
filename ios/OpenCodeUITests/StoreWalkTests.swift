import XCTest

/// Temporary: what a stranger meets in the first five minutes on the iPhone, with and without a computer.
@MainActor
final class StoreWalkTests: XCTestCase {
  private let app = XCUIApplication()
  private let env = ProcessInfo.processInfo.environment
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  private func shot(_ name: String) {
    let folder = URL(fileURLWithPath: env["STORE_SHOTS"]!)
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    let words = (app.buttons.allElementsBoundByIndex + app.staticTexts.allElementsBoundByIndex).prefix(80).filter(\.exists).map(\.label).filter { !$0.isEmpty }
    print("SHOT \(name) | \(words.map { String($0.prefix(60)) }.joined(separator: " · "))")
  }

  private func alertShot(_ name: String, answer: [String]) {
    guard springboard.alerts.firstMatch.waitForExistence(timeout: 4) else { return }
    print("ALERT \(springboard.alerts.firstMatch.label)")
    shot(name)
    for label in answer where springboard.alerts.buttons[label].exists { springboard.alerts.buttons[label].tap(); return }
  }

  @discardableResult
  private func press(_ label: String, wait: TimeInterval = 15) -> Bool {
    let query = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND (elementType == 9 OR elementType == 48 OR elementType == 75)", label)).firstMatch
    guard query.waitForExistence(timeout: wait) else { print("NOT THERE \(label)"); return false }
    query.tap()
    sleep(3)
    return true
  }

  func testStranger() throws {
    continueAfterFailure = true
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    let add = app.buttons["Add Server Manually"]
    let end = Date(timeIntervalSinceNow: 180)
    while !add.exists, Date() < end { sleep(1) }
    sleep(6)
    shot("01-first-screen")
    if press("CLI") || press("Terminal", wait: 1) { shot("02-cli") }
    if press("Scan Code") {
      alertShot("03-camera-question", answer: ["Don’t Allow", "Don't Allow"])
      sleep(2)
      shot("04-scan")
      for label in ["Cancel", "Close", "Back"] where app.buttons[label].exists { app.buttons[label].firstMatch.tap(); sleep(2); break }
    }
    if !add.waitForExistence(timeout: 5) { app.terminate(); app.launch(); _ = add.waitForExistence(timeout: 60); sleep(4) }
    add.tap()
    sleep(2)
    shot("05-add-server")
    let link = app.textFields["Pairing link"]
    if link.waitForExistence(timeout: 10) {
      link.tap()
      link.typeText("http://192.168.1.20:4096")
      app.buttons["Connect"].firstMatch.tap()
      alertShot("06-network-question", answer: ["Allow", "OK"])
      sleep(25)
      shot("07-no-computer-there")
    }
    app.terminate()
    app.launch()
    _ = add.waitForExistence(timeout: 90)
    sleep(4)
    shot("08-back-again")

    // With a computer: the review server.
    add.tap()
    if link.waitForExistence(timeout: 10) {
      link.tap()
      link.typeText(env["STORE_SERVER"]!)
      app.buttons["Connect"].firstMatch.tap()
      let password = app.secureTextFields["Password"]
      if password.waitForExistence(timeout: 60) {
        shot("09-password")
        password.tap()
        password.typeText(env["STORE_PASSWORD"]! + "\n")
      }
    }
    let composer = app.textViews.firstMatch
    XCTAssertTrue(composer.waitForExistence(timeout: 180), "never connected")
    sleep(3)
    alertShot("10-notification-question", answer: ["Don’t Allow", "Don't Allow"])
    shot("11-home")
    if press("Open sessions") { shot("12-sessions") }
    if press("Settings") {
      sleep(2)
      shot("13-settings")
      app.swipeUp()
      sleep(1)
      shot("14-settings-lower")
      app.swipeDown()
      sleep(1)
      for name in ["Models", "Voice", "About"] {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        guard row.waitForExistence(timeout: 4), row.isHittable else { print("NOT THERE settings \(name)"); continue }
        row.tap()
        sleep(3)
        shot("15-settings-\(name.lowercased())")
        app.navigationBars.buttons.firstMatch.tap()
        sleep(2)
      }
    }
    print("WALK done")
  }
}
