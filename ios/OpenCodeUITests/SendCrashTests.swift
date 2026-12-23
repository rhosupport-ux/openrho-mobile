import XCTest

/// Temporary: does pressing Send in a new session kill the App Store build (Neo's film, 12-22)?
@MainActor
final class SendCrashTests: XCTestCase {
  private let app = XCUIApplication()
  private let env = ProcessInfo.processInfo.environment
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

  private func shot(_ name: String) {
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: env["STORE_SHOTS"]!).appendingPathComponent("\(name).png"))
    print("SHOT \(name) state=\(app.state.rawValue)")
  }

  private func answerAlert() {
    guard springboard.alerts.firstMatch.waitForExistence(timeout: 4) else { return }
    print("ALERT \(springboard.alerts.firstMatch.label)")
    for label in ["Don’t Allow", "Don't Allow", "Allow", "OK"] where springboard.alerts.buttons[label].exists { springboard.alerts.buttons[label].tap(); return }
  }

  private func send(_ name: String, keyboard: Bool) {
    let composer = app.textViews.firstMatch
    guard composer.waitForExistence(timeout: 90) else { return XCTFail("\(name): no composer") }
    composer.tap()
    sleep(2)
    composer.typeText("Hey")
    if !keyboard {
      app.terminate()
      app.launch()
      XCTAssertTrue(composer.waitForExistence(timeout: 90))
      sleep(8)
    }
    shot("\(name)-before")
    let button = app.buttons.matching(NSPredicate(format: "label == 'Send'")).firstMatch
    guard button.waitForExistence(timeout: 20) else { print(app.debugDescription); return XCTFail("\(name): no Send") }
    button.tap()
    usleep(700_000)
    shot("\(name)-after")
    sleep(4)
    print("RESULT \(name) \(app.state == .runningForeground ? "ALIVE" : "CRASHED state=\(app.state.rawValue)")")
    XCTAssertEqual(app.state, .runningForeground, name)
    shot("\(name)-later")
    if app.state != .runningForeground { app.launch(); sleep(6) }
  }

  func testSend() throws {
    continueAfterFailure = true
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    let add = app.buttons["Add Server Manually"]
    XCTAssertTrue(add.waitForExistence(timeout: 180))
    sleep(4)
    add.tap()
    let link = app.textFields["Pairing link"]
    XCTAssertTrue(link.waitForExistence(timeout: 20))
    link.tap()
    link.typeText(env["STORE_SERVER"]!)
    app.buttons["Connect"].firstMatch.tap()
    answerAlert()
    let password = app.secureTextFields["Password"]
    if password.waitForExistence(timeout: 60) {
      password.tap()
      password.typeText(env["STORE_PASSWORD"]! + "\n")
    }
    XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 180), "never connected")
    sleep(5)
    answerAlert()
    shot("00-connected")
    send("1-keyboard", keyboard: true)
    send("2-restored-draft", keyboard: false)
    print("WALK done")
  }
}
