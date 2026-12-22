import XCTest

/// Temporary, never merged: the first screen and the sign-in sheet, photographed.
@MainActor
final class SignInWalkTests: XCTestCase {
  private let app = XCUIApplication()

  private func shot(_ name: String) {
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STORE_SHOTS"]!)
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    let words = (app.buttons.allElementsBoundByIndex + app.staticTexts.allElementsBoundByIndex).prefix(60).filter(\.exists).map(\.label).filter { !$0.isEmpty }
    print("SHOT \(name) | \(words.map { String($0.prefix(60)) }.joined(separator: " · "))")
  }

  func testFirstScreenAndSignIn() throws {
    continueAfterFailure = true
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch()
    let signIn = app.buttons["Sign in with RHOBEAR"]
    XCTAssertTrue(signIn.waitForExistence(timeout: 180))
    sleep(6)
    shot("01-first-screen")
    signIn.tap()
    XCTAssertTrue(app.buttons["account-sign-in-apple"].waitForExistence(timeout: 60), "no ways in")
    sleep(1)
    shot("02-sign-in")
    app.buttons["Email Me a Sign-In Link Instead"].tap()
    sleep(1)
    shot("03-email")
    app.buttons["Close"].tap()
    sleep(2)
    app.buttons["Add Server Manually"].tap()
    let link = app.textFields["Pairing link"]
    XCTAssertTrue(link.waitForExistence(timeout: 10))
    link.tap()
    link.typeText("http://192.168.1.20:4096")
    app.buttons["Connect"].firstMatch.tap()
    sleep(30)
    shot("04-nothing-there")
  }
}
