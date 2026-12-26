import XCTest

/// Temporary, never merged: the person's own terminals against a real computer with a real tmux and three stand-in programs.
@MainActor
final class TerminalsWalkTests: XCTestCase {
  private let app = XCUIApplication()
  private let env = ProcessInfo.processInfo.environment
  private var key: String { env["WALK_KEY"] ?? "" }
  private var bad: [String] = []

  private struct Listing: Decodable {
    struct Data: Decodable { var terminals: [Tile] }
    struct Tile: Decodable { struct Tmux: Decodable { var session: String }; var tmux: Tmux?; var lines: [String]? }
    var data: Data
  }

  private func lines(_ session: String) async -> String {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:8272/api/experimental/terminals")!)
    request.setValue("Basic " + Foundation.Data("opencode:\(key)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
    guard let (data, _) = try? await URLSession.shared.data(for: request), let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return "NO ANSWER" }
    return listing.data.terminals.first { $0.tmux?.session == session }?.lines?.joined(separator: "\n") ?? "NOT THERE"
  }
  /// What really stands in the terminal at the computer.
  private func computer(_ session: String, _ words: String, _ name: String) async {
    var last = ""
    for _ in 0..<15 {
      last = await lines(session)
      if last.contains(words) { return check(name, true) }
      await pause(1)
    }
    print("WALK AT THE COMPUTER", last.suffix(400)); check(name, false)
  }
  private func check(_ name: String, _ ok: Bool) { print("WALK", ok ? "OK  " : "BAD ", name); if !ok { bad.append(name) } }
  private func shot(_ name: String) {
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(env["WALK_SHOTS"] ?? "/tmp")/\(name).png"))
    var seen: [String] = []
    func read(_ element: any XCUIElementSnapshot) { if !element.label.isEmpty, !seen.contains(element.label) { seen.append(element.label) }; element.children.forEach(read) }
    if let all = try? app.snapshot() { read(all) }
    print("WALK SEEN", name, seen.prefix(45).map { String($0.prefix(60)) })
  }
  private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
  private func tile(_ words: String) -> XCUIElement {
    app.buttons.matching(NSPredicate(format: "identifier == 'terminal-tile' AND label CONTAINS %@", words)).firstMatch
  }
  private var shell: XCUIElement { app.descendants(matching: .any)["terminal"].firstMatch }
  private func swipe(from: CGFloat, to: CGFloat, y: CGFloat = 0.3) {
    app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y))
      .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y)), withVelocity: .fast, thenHoldForDuration: 0)
  }

  func testTerminals() async throws {
    continueAfterFailure = true
    app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    app.launchEnvironment = ["OPENCODE_LAB_SERVER_URL": "http://127.0.0.1:8272", "OPENCODE_PASSWORD": key, "OPENCODE_LAB_SERVER_NAME": "Studio"]
    app.launch(); await pause(6); shot("00-start")
    let open = app.buttons["Open chats"].firstMatch
    if open.waitForExistence(timeout: 20) { open.tap() }
    await pause(2); shot("01-drawer")
    let row = app.buttons["drawer-terminals"].firstMatch
    check("the drawer has Terminals", row.waitForExistence(timeout: 10)); if row.exists { row.tap() }
    await pause(3); shot("02-lock")
    // The Mac outside shows the phone the right face again and again.
    let first = tile("claude-c")
    check("the list opens after the lock", first.waitForExistence(timeout: 40)); await pause(4); shot("03-list")
    check("one needs the person", tile("Needs you").exists); check("one works", tile("Working").exists)
    guard first.exists else { return XCTFail("no list: \(app.debugDescription.suffix(4000))") }
    first.tap(); await pause(4); shot("04-shell")
    check("the keyboard is there at once", app.keyboards.firstMatch.waitForExistence(timeout: 5))
    // The system's own lesson about its keyboard, on a phone nobody has typed on.
    let lesson = app.buttons["Continue"].firstMatch
    if lesson.exists { print("WALK the keyboard's lesson is closed"); lesson.tap(); await pause(2) }
    print("WALK typing"); app.typeText("x"); print("WALK typed"); await computer("claude-c", "Last key: x", "a letter arrives"); shot("05-letter")
    // The library's own row of keys has no names for a reader: pressed by its place.
    let keys = app.keyboards.firstMatch.frame.minY - 24
    print("WALK KEYS", app.keyboards.firstMatch.frame, app.descendants(matching: .button).allElementsBoundByIndex.map { "\($0.label)@\(Int($0.frame.midX)),\(Int($0.frame.midY))" }.suffix(60))
    func press(_ label: String, _ fallback: CGFloat) {
      let button = app.buttons.matching(NSPredicate(format: "label ==[c] %@", label)).allElementsBoundByIndex.first { $0.frame.midY < app.keyboards.firstMatch.frame.minY + 50 }
      if let button { button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() } else {
        print("WALK NO BUTTON", label); app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: fallback, dy: keys)).tap()
      }
    }
    press("esc", 16); await computer("claude-c", "Last key: Esc", "Esc arrives")
    press("Arrow Down", 250); await computer("claude-c", "Last key: Down", "an arrow arrives"); shot("06-keys")
    press("ctrl", 50); app.typeText("c"); await computer("claude-c", "Stopped with Ctrl C", "Ctrl C arrives")
    app.typeText("echo grüße 123\n"); await computer("claude-c", "grüße 123", "a whole line runs in the shell"); shot("07-line")
    shell.pinch(withScale: 1.5, velocity: 1.5); await pause(2); shot("08-larger"); shell.pinch(withScale: 0.67, velocity: -1.5); await pause(2); shot("09-smaller")
    swipe(from: 0.85, to: 0.2); await pause(4); shot("10-next")
    swipe(from: 0.35, to: 0.95); await pause(3); swipe(from: 0.35, to: 0.95); await pause(4); shot("11-before")
    app.typeText("y\n"); await computer("claude-b", "Both prices are changed", "the answer arrives at the one that asked"); shot("12-answered")
    XCUIDevice.shared.orientation = .landscapeLeft; await pause(4); shot("13-landscape"); XCUIDevice.shared.orientation = .portrait; await pause(3)
    XCUIDevice.shared.press(.home); await pause(8); app.activate(); await pause(5); shot("14-back-from-elsewhere")
    check("still in the shell", shell.exists)
    swipe(from: 0.0, to: 0.7); await pause(3); shot("15-list-again"); check("a swipe from the edge is back at the list", tile("claude-c").isHittable)
    let new = app.buttons["New Terminal"].firstMatch
    if new.exists { new.tap(); await pause(4); shot("16-new-shell") } else { check("New Terminal is there", false) }
    check("still running", app.state == .runningForeground)
    print("WALK RESULT", bad.isEmpty ? "GOOD" : "BAD: \(bad.joined(separator: "; "))"); XCTAssertEqual(bad, [])
  }
}
