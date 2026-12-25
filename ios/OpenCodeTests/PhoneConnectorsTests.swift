import ComposableArchitecture
import Foundation
import PhoneConnectors
import PhoneModels
import Testing
@testable import OpenCode

@MainActor
struct PhoneConnectorsTests {
  // MARK: The book

  nonisolated private static func tools(_ names: [String]) -> [PhoneConnectorTool] {
    names.map { PhoneConnectorTool(name: $0, summary: $0, schema: Data("{}".utf8), onlyReads: false) }
  }

  private func book(
    _ file: URL, keys: KeychainStorage = .inMemory(), changes: LockIsolated<Int> = LockIsolated(0), forgotten: LockIsolated<[String]> = LockIsolated([]),
    list: @escaping @Sendable (PhoneConnectorCard) throws -> [PhoneConnectorTool]
  ) -> PhoneConnectorBook {
    PhoneConnectorBook(
      file: file, keys: keys,
      reach: PhoneConnectorReach(
        list: { try list($0) },
        tool: { _, tool, name in PhoneTool(name: name, summary: tool.summary, schema: tool.schema, effect: .writes) { _ in "" } },
        forget: { card in forgotten.withValue { $0.append(card.name) } }
      ),
      changed: { changes.withValue { $0 += 1 } }
    )
  }

  private func place() -> URL { URL.temporaryDirectory.appending(path: "connectors-\(UUID().uuidString)/Connectors.json") }

  @Test func aSmallConnectorIsOnAtOnceAndStaysAfterAReopen() async throws {
    let file = place(), changes = LockIsolated(0)
    let first = book(file, changes: changes) { _ in Self.tools(["search", "read"]) }
    try await first.add(" Mcp.Example.com/mcp ", key: "")
    let card = try #require(await first.all().first)
    #expect(card.address.absoluteString == "https://mcp.example.com/mcp")
    #expect(card.name == "example.com")
    #expect(card.on == ["search", "read"])
    #expect(changes.value == 1)
    let again = book(file) { _ in [] }
    #expect(await again.all() == [card])
    #expect(await again.tools().map(\.name) == ["search", "read"])
  }

  @Test func neverMoreThanEightToolsAndOnlyPickedOnes() async throws {
    let many = book(place()) { _ in Self.tools((1...12).map { "tool\($0)" }) }
    try await many.add("https://big.test/mcp", key: "")
    let id = try #require(await many.all().first).id
    #expect(await many.tools().isEmpty)
    for number in 1...8 { try await many.turn("tool\(number)", on: true, in: id) }
    #expect(await many.tools().count == 8)
    await #expect(throws: PhoneConnectorProblem.self) { try await many.turn("tool9", on: true, in: id) }
    try await many.turn("tool1", on: false, in: id)
    try await many.turn("tool9", on: true, in: id)
    #expect(await many.tools().map(\.name) == ["tool2", "tool3", "tool4", "tool5", "tool6", "tool7", "tool8", "tool9"])
  }

  @Test func twoToolsOfOneNameStayApart() async throws {
    let two = book(place()) { _ in Self.tools(["search"]) }
    try await two.add("https://one.test/mcp", key: "")
    try await two.add("https://two.test/mcp", key: "")
    #expect(await two.tools().map(\.name) == ["search", "search_2"])
  }

  @Test func aFailedOneLeavesNothingBehind() async throws {
    let keys = KeychainStorage.inMemory(), seen = LockIsolated<[String]>([]), forgotten = LockIsolated<[String]>([])
    let failing = book(place(), keys: keys, forgotten: forgotten) { card in
      seen.withValue { $0.append(card.id) }
      #expect(keys.data(for: card.id) == Data("secret".utf8))
      throw PhoneConnectorError.noAnswer
    }
    await #expect(throws: PhoneConnectorError.noAnswer) { try await failing.add("https://gone.test/mcp", key: "secret") }
    #expect(await failing.all().isEmpty)
    #expect(keys.data(for: try #require(seen.value.first)) == nil)
    #expect(forgotten.value == ["gone.test"])
    await #expect(throws: PhoneConnectorProblem.self) { try await failing.add("not an address", key: "") }
  }

  @Test func checkingAgainKeepsTheSwitchesAndStartsNewToolsOff() async throws {
    let names = LockIsolated(["search", "read"])
    let changing = book(place()) { _ in Self.tools(names.value) }
    try await changing.add("https://one.test/mcp", key: "")
    let id = try #require(await changing.all().first).id
    names.setValue(["search", "send"])
    try await changing.renew(id)
    let card = try #require(await changing.all().first)
    #expect(card.tools.map(\.name) == ["search", "send"])
    #expect(card.on == ["search"])
    try await changing.remove(id)
    #expect(await changing.all().isEmpty)
  }

  // MARK: The way back from a sign-in page

  @Test(.timeLimit(.minutes(1))) func theAnswerComesBackToThePhone() async throws {
    // The door is on this phone itself, so the block on real addresses steps aside.
    try await TestNetworkBlock.withRealNetworkAllowed {
      let door = try await SignInReturn()
      defer { door.close() }
      #expect(door.address.host == "127.0.0.1")
      let icon = try await URLSession.shared.data(from: door.address.deletingLastPathComponent().appending(path: "favicon.ico")).1
      #expect((icon as? HTTPURLResponse)?.statusCode == 404)
      async let answer = door.answer()
      let page = try await URLSession.shared.data(from: #require(URL(string: door.address.absoluteString + "?code=abc&state=xyz"))).0
      #expect(String(decoding: page, as: UTF8.self).contains("You can go back"))
      #expect(try await answer.absoluteString == door.address.absoluteString + "?code=abc&state=xyz")
    }
  }

  @Test func onlyTheSignInsAnswerCounts() {
    #expect(SignInReturn.query(of: "GET /return?code=1&state=2 HTTP/1.1\r\nHost: x\r\n\r\n") == "code=1&state=2")
    #expect(SignInReturn.query(of: "GET /return?error=access_denied HTTP/1.1\r\n") == "error=access_denied")
    #expect(SignInReturn.query(of: "GET /return?other=1 HTTP/1.1\r\n") == nil)
    #expect(SignInReturn.query(of: "POST /return?code=1 HTTP/1.1\r\n") == nil)
    #expect(SignInReturn.query(of: "GET /favicon.ico HTTP/1.1\r\n") == nil)
    #expect(SignInReturn.query(of: "") == nil)
  }

  // MARK: The page

  @Test func connectingClearsTheFieldsAndAProblemKeepsThem() async {
    let card = PhoneConnectorCard(id: "1", name: "one.test", address: URL(string: "https://one.test/mcp")!, tools: Self.tools(["search"]), on: ["search"])
    let answers = LockIsolated<[PhoneConnectorsClient.Answer]>([.failure(PhoneConnectorProblem("Nothing answered.")), .success([card])])
    let asked = LockIsolated<[String]>([])
    let store = TestStore(initialState: PhoneConnectorsFeature.State()) { PhoneConnectorsFeature() } withDependencies: {
      $0.phoneConnectors.add = { address, key in
        asked.withValue { $0.append("\(address)|\(key)") }
        return answers.withValue { $0.removeFirst() }
      }
    }
    await store.send(.addTapped)
    await store.send(.addressChanged("one.test/mcp")) { $0.address = "one.test/mcp" }
    await store.send(.keyShown) { $0.showsKey = true }
    await store.send(.keyChanged(" k ")) { $0.key = " k " }
    await store.send(.addTapped) { $0.working = "adding" }
    await store.receive(.changed(.failure(PhoneConnectorProblem("Nothing answered.")))) {
      $0.working = nil
      $0.problem = "Nothing answered."
    }
    await store.send(.addTapped) {
      $0.working = "adding"
      $0.problem = nil
    }
    await store.receive(.changed(.success([card]))) {
      $0.working = nil
      $0.cards = [card]
      $0.address = ""
      $0.key = ""
      $0.showsKey = false
    }
    #expect(asked.value == ["one.test/mcp|k", "one.test/mcp|k"])
    await store.send(.removeTapped("1")) { $0.confirmingRemove = card }
    await store.send(.removeConfirmed) {
      $0.confirmingRemove = nil
      $0.working = "1"
    }
    await store.receive(.changed(.success([]))) {
      $0.working = nil
      $0.cards = []
    }
  }

  @Test func signingOutTakesOnlyOurOwnConnectorAway() async {
    let other = PhoneConnectorCard(id: "1", name: "one.test", address: URL(string: "https://one.test/mcp")!, tools: [], on: [])
    let ours = PhoneConnectorCard(id: "2", name: "RHOBEAR", address: PhoneConnectorCard.ours, tools: [], on: [])
    let removed = LockIsolated<[String]>([])
    var client = PhoneConnectorsClient()
    client.all = { [other, ours] }
    client.remove = { id in
      removed.withValue { $0.append(id) }
      return .success([])
    }
    await client.forgetOurs()
    #expect(removed.value == ["2"])
  }
}
