import XCTest

/// Temporary, never merged: does what the build box asks, one job at a time, and answers with what is on screen.
@MainActor
final class RemoteHandsTests: XCTestCase {
  private let app = XCUIApplication()
  private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  private let env = ProcessInfo.processInfo.environment

  private func request(_ path: String, method: String = "GET", body: Data? = nil) async -> Data? {
    var request = URLRequest(url: URL(string: env["HANDS_URL"]! + path)!, timeoutInterval: 60)
    request.httpMethod = method
    request.httpBody = body
    request.setValue("Bearer " + env["HANDS_TOKEN"]!, forHTTPHeaderField: "Authorization")
    guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return data
  }

  /// Without waiting for an app that never stands still (the orb).
  private func now<T>(_ body: () -> T) -> T {
    let selector = NSSelectorFromString("_performWithInteractionOptions:block:")
    guard app.responds(to: selector) else { return body() }
    typealias Perform = @convention(c) (AnyObject, Selector, UInt, @convention(block) () -> Void) -> Void
    let perform = unsafeBitCast(app.method(for: selector), to: Perform.self)
    return withoutActuallyEscaping(body) { body in
      var result: T?
      perform(app, selector, 0b11) { result = body() }
      return result ?? body()
    }
  }

  private func find(_ job: [String: Any], in root: XCUIApplication) -> XCUIElement {
    let key = job["id"] != nil ? "identifier" : "label"
    let value = (job["id"] ?? job["label"] ?? "") as! String
    let query = root.descendants(matching: .any).matching(NSPredicate(format: job["begins"] != nil ? "\(key) BEGINSWITH %@" : "\(key) == %@", value))
    return query.element(boundBy: job["nth"] as? Int ?? 0)
  }

  private func point(_ job: [String: Any], _ x: String, _ y: String) -> XCUICoordinate {
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: job[x] as? Double ?? 0, dy: job[y] as? Double ?? 0))
  }

  private func act(_ job: [String: Any]) async -> String {
    let root = job["springboard"] != nil ? springboard : app
    switch job["op"] as? String {
    case "launch":
      app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
      app.launchEnvironment = job["env"] as? [String: String] ?? [:]
      app.launch()
      return "launched"
    case "stop":
      app.terminate()
      return "stopped"
    case "tap":
      let element = find(job, in: root)
      guard element.waitForExistence(timeout: job["wait"] as? Double ?? 10) else { return "NOT THERE" }
      let frame = element.frame
      now { root.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap() }
      return "tapped \(element.label) \(frame)"
    case "point":
      now { point(job, "x", "y").tap() }
      return "tapped"
    case "hold":
      now { point(job, "x", "y").press(forDuration: job["seconds"] as? Double ?? 1) }
      return "held"
    case "drag":
      now { point(job, "x", "y").press(forDuration: 0.05, thenDragTo: point(job, "tox", "toy"), withVelocity: XCUIGestureVelocity(rawValue: CGFloat(job["speed"] as? Double ?? 600)), thenHoldForDuration: job["hold"] as? Double ?? 0) }
      return "dragged"
    case "type":
      now { app.typeText(job["text"] as? String ?? "") }
      return "typed"
    case "wait":
      return find(job, in: root).waitForExistence(timeout: job["wait"] as? Double ?? 30) ? "there" : "NOT THERE"
    case "shot":
      _ = await request("/file/\(job["name"] as? String ?? "shot").png", method: "PUT", body: XCUIScreen.main.screenshot().pngRepresentation)
      return "shot"
    case "tree":
      guard let tree = try? root.snapshot() else { return "no snapshot" }
      var lines: [String] = []
      func walk(_ node: any XCUIElementSnapshot) {
        if !node.label.isEmpty || !node.identifier.isEmpty {
          let f = node.frame
          lines.append("\(node.elementType.rawValue) [\(node.label.prefix(90))] #\(node.identifier) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)) \((node.value as? String ?? "").prefix(60))")
        }
        node.children.forEach(walk)
      }
      walk(tree)
      return lines.joined(separator: "\n")
    default:
      return "unknown job"
    }
  }

  func testHands() async throws {
    continueAfterFailure = true
    let end = Date(timeIntervalSinceNow: 3 * 3600)
    while Date() < end {
      guard let data = await request("/next?who=ui"), let job = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = job["job"] as? String else {
        try await Task.sleep(for: .seconds(1))
        continue
      }
      if job["op"] as? String == "end" { _ = await request("/done/\(id)", method: "POST", body: Data("ended".utf8)); return }
      let answer = await act(job)
      _ = await request("/done/\(id)", method: "POST", body: Data(answer.utf8))
    }
  }
}
