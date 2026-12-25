import XCTest

/// Temporary, never merged: the code of `/remote-control` against a real computer.
@MainActor
final class OneChatWalkTests: XCTestCase {
  private let app = XCUIApplication()
  private let env = ProcessInfo.processInfo.environment
  private var key: String { env["WALK_KEY"] ?? "" }
  private var bad: [String] = []
  private let others = ["Summer list", "Fixing the shop page"]

  private func ask(_ path: String, _ body: String? = nil) async -> String {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:8262\(path)")!)
    request.setValue("Bearer phone-\(key)", forHTTPHeaderField: "Authorization")
    if let body { request.httpMethod = "POST"; request.httpBody = Data(body.utf8) }
    guard let (data, _) = try? await URLSession.shared.data(for: request) else { return "" }
    return String(decoding: data, as: UTF8.self)
  }
  private func step(_ words: String) async { _ = await ask("/walk/step", words); print("WALK STEP", words) }
  private func check(_ name: String, _ ok: Bool) { print("WALK", ok ? "OK  " : "BAD ", name); if !ok { bad.append(name) } }
  private func shot(_ name: String) {
    try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(env["WALK_SHOTS"] ?? "/tmp")/ios-\(name).png"))
    let seen = app.descendants(matching: .any).allElementsBoundByIndex.prefix(400).map(\.label).filter { !$0.isEmpty }
    print("WALK SEEN", name, seen.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(60).map { String($0.prefix(70)) })
  }
  private func has(_ words: String, _ seconds: TimeInterval) -> Bool {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", words, words)).firstMatch.waitForExistence(timeout: seconds)
  }
  private func press(_ label: String, _ seconds: TimeInterval = 10) {
    let button = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    guard button.waitForExistence(timeout: seconds) else { print("WALK NOT THERE", label); return }
    button.isHittable ? button.tap() : button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
  }
  /// As from the mail or the camera: the system opens it, and the running app stays as it is (`app.open` starts it anew).
  private func arrive(_ url: URL) async {
    XCUIDevice.shared.system.open(url)
    let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
    if ask.waitForExistence(timeout: 6) { ask.tap(); print("WALK the system asked, Open pressed") }
  }
  private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

  func testTheCodeOpensOneChat() async throws {
    continueAfterFailure = true
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launch(); await pause(5); shot("0-first-start")
    await step("phone is up, show the code")
    var link = ""
    for _ in 0..<120 where link.isEmpty { link = await ask("/walk/link"); if link.isEmpty { await pause(5) } }
    check("the code is the agreed shape", link.wholeMatch(of: /openrho:\/\/session\/ses_\w+\?server=[0-9a-f]{12}/) != nil)
    guard let url = URL(string: link), !link.isEmpty else { return XCTFail("no link") }
    await arrive(url); await pause(5); shot("1-code-opened-signed-out")
    press("Email me a link", 15)
    let email = app.textFields.firstMatch
    check("the box for the address is there", email.waitForExistence(timeout: 20))
    for turn in 0..<3 where !has("We sent", 1) {
      email.tap(); await pause(2)
      let there = email.value as? String ?? ""
      print("WALK BOX", turn, email.label, there, "keyboard", app.keyboards.count)
      if there != "ann@example.com" { email.typeText("ann@example.com") }
      print("WALK TYPED", email.value as? String ?? "-"); shot("2-typed-\(turn)")
      email.typeText("\n"); await pause(4)
    }
    shot("2-link-sent")
    // Not signed in: stop here, so the computer's code is not used up.
    guard has("We sent", 1) else { check("the sign-in link was asked for", false); return XCTFail("no sign-in: \(app.debugDescription.suffix(6000))") }
    await arrive(URL(string: "openrho://auth/done?handoff=walk&code=\(key.suffix(24))")!); await pause(8); shot("3-signed-in")
    if env["WALK_DRY"] != nil {
      check("signed in: nothing asks for it any more", !app.buttons["Email me a link"].exists); await pause(15); shot("4-computer-away")
      print("WALK REHEARSAL", bad.isEmpty ? "GOOD" : "BAD: \(bad.joined(separator: "; "))"); XCTAssertEqual(bad, []); return
    }
    let opened = has(env["WALK_FIRST"]!, 60)
    check("the chat opened by itself: its words are there", opened); shot("4-chat")
    guard opened else { return XCTFail("the chat did not open: \(bad)") }
    check("no other chat is on the screen", !others.contains { has($0, 1) })
    await step("write from the terminal: say BRIDGE")
    check("what the terminal wrote is on the phone", has("BRIDGE", 25)); shot("5-from-the-terminal")
    let message = app.textViews["Message"].firstMatch
    if message.waitForExistence(timeout: 10) { message.tap(); message.typeText("say HARBOUR") }
    shot("6-typed"); press("Send"); check("what the phone wrote is in the chat", has("HARBOUR", 60)); await pause(6); shot("7-from-the-phone")
    await step("phone wrote HARBOUR")
    press("Open chats"); await pause(3); shot("8-chats")
    check("the list has no New Chat", !app.buttons["New Chat"].exists); check("this chat is in the list", has("Front page", 2)); check("no other chat is in the list", !others.contains { has($0, 1) })
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap(); await pause(2)
    await step("switch it off now")
    check("the phone says that it ended", has("no longer on your", 90) || has("Phone access is off", 30)); shot("9-off")
    if message.exists { message.tap(); message.typeText("hello"); press("Send", 4); await pause(8) }
    shot("10-after-off"); check("still running", app.state == .runningForeground)
    await step("done")
    print("WALK RESULT", bad.isEmpty ? "GOOD" : "BAD: \(bad.joined(separator: "; "))"); XCTAssertEqual(bad, [])
  }
}
