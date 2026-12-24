import XCTest

/// For You on the real screen: one card that asks, one that shows a picture.
///
/// Needs `scripts/for-you-fixture.py` (port 4115); skips itself without it.
@MainActor
final class ForYouUITests: FixtureUITestCase {
  override var serverURL: String { "http://127.0.0.1:4115" }

  private struct Post: Decodable, Equatable {
    var sessionID: String
    var text: String
  }

  private struct State: Decodable {
    var posts: [Post]
    var cards: [String]
  }

  private func fixtureState(_ path: String = "state", method: String = "GET") async throws -> State {
    var request = URLRequest(url: try XCTUnwrap(URL(string: "\(serverURL)/fixture/\(path)")), timeoutInterval: 5)
    request.httpMethod = method
    return try JSONDecoder().decode(State.self, from: try await URLSession.shared.data(for: request).0)
  }

  private func openForYou(appearance: String = "light") async throws {
    continueAfterFailure = false
    do { _ = try await fixtureState("reset", method: "POST") } catch { throw XCTSkip("Start scripts/for-you-fixture.py first") }
    launch(arguments: interfaceStyleArguments(appearance))
    let openSessions = button("Open sessions")
    XCTAssertTrue(openSessions.waitForExistence(timeout: 60))
    tap(openSessions)
    let row = app.buttons["drawer-catch-up"]
    XCTAssertTrue(row.waitForExistence(timeout: 30))
    XCTAssertTrue(row.label.contains("For You"), row.label)
    tap(row)
    XCTAssertTrue(text(containing: "Which colour").waitForExistence(timeout: 20))
  }

  func testATapAnswersAndDoneTakesTheOtherCardAway() async throws {
    try await openForYou()
    XCTAssertFalse(app.buttons["Done"].exists, "a card that asks has no Done")
    try await Task.sleep(for: .seconds(2))
    saveScreen("ph-L2-iphone-1-asks", into: "for-you")
    tap(button("Purple"))

    XCTAssertTrue(text(containing: "The night picture is ready").waitForExistence(timeout: 20), "the answered card leaves by itself")
    try await Task.sleep(for: .seconds(4))
    saveScreen("ph-L2-iphone-2-shows", into: "for-you")
    let answered = try await fixtureState()
    XCTAssertEqual(answered.posts, [Post(sessionID: "ses_for_you_asks", text: "Purple")])

    tap(app.buttons["Done"])
    try await waitUntil(timeout: 20) { !self.app.buttons["Leave For You"].exists }
    let done = try await fixtureState()
    XCTAssertEqual(done.cards, [])
    XCTAssertEqual(done.posts.count, 1, "Done says nothing to the agent")
  }

  func testTheAnswerInOnesOwnWordsArrivesWhole() async throws {
    try await openForYou(appearance: "dark")
    let composer = app.descendants(matching: .any)["session-composer"]
    XCTAssertTrue(composer.waitForExistence(timeout: 10))
    let field = app.textViews.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 10))
    field.tap()
    field.typeText("Purple, but a bit darker")
    saveScreen("ph-L2-iphone-3-own-words", into: "for-you")
    tap(button("Send"))
    XCTAssertTrue(text(containing: "The night picture is ready").waitForExistence(timeout: 20))
    let said = try await fixtureState()
    XCTAssertEqual(said.posts, [Post(sessionID: "ses_for_you_asks", text: "Purple, but a bit darker")])
  }
}
