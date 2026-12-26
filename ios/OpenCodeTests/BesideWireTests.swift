// OpenRho origin: new file.
import Foundation
import Testing
@testable import OpenCode

/// The side chat of a talk: what it may do, and what it is told.
struct BesideWireTests {
  private func values(_ json: String) throws -> [OpenCodeJSONValue] {
    try JSONDecoder().decode([OpenCodeJSONValue].self, from: Data(json.utf8))
  }

  private func rules(_ own: String) throws -> [String] {
    guard case let .array(rules) = BesideRules.of(try values(own)) else { return [] }
    return rules.map { rule in ["action", "resource", "effect"].compactMap { rule.object?[$0]?.string }.joined(separator: " ") }
  }

  @Test func itOnlyLooksAndNothingThePersonClosedIsOpened() throws {
    #expect(try rules("[]") == ["* * deny", "tell_main_chat * allow", "stop_main_chat * allow"])
    let own = try rules(#"""
      [{"action":"*","resource":"*","effect":"allow"},{"action":"edit","resource":"*","effect":"allow"},
       {"action":"read","resource":"*.env","effect":"ask"},{"action":"shell","resource":"*","effect":"allow"}]
      """#)
    #expect(own.first == "* * deny")
    let open = try #require(own.firstIndex(of: "read * allow"))
    let shut = try #require(own.firstIndex(of: "read *.env deny"))
    #expect(shut > open, "what asks first is refused: nobody would see the question")
    #expect(!own.contains { $0.hasPrefix("edit") || $0.hasPrefix("shell") })
  }

  @Test func theNotesAreReadFromTheChatItself() throws {
    let messages = try values(#"""
      [{"id":"m1","type":"user","text":"Old one"},{"id":"m2","type":"assistant","content":[{"type":"text","text":"Old answer"}]},
       {"id":"m3","type":"user","text":"Voice delegation. Header.\n{\"instruction\":\"Change the prices\"}"},
       {"id":"m4","type":"assistant","content":[
         {"type":"tool","name":"edit","state":{"status":"completed","input":{"filePath":"shop/prices.ts"}}},
         {"type":"tool","name":"shell","state":{"status":"completed","input":{"command":"bun test","description":"Run the tests"}}},
         {"type":"tool","name":"shell","state":{"status":"running","input":{"command":"bun run build"}}},
         {"type":"text","text":"Prices are changed."}]}]
      """#)
    #expect(BesideNotes.read(messages, since: "m2", waiting: ["Then the logo"]) == [
      "asked": .string("Change the prices"), "said": .string("Prices are changed."),
      "changed": .array([.string("shop/prices.ts")]), "ran": .array([.string("Run the tests")]),
      "now": .string("shell bun run build"), "waiting": .array([.string("Then the logo")]),
    ], "what the side chat has already is not told again")
  }

  @Test func itsTwoToolsAreReadFromTheirOwnResults() throws {
    let messages = try values(#"""
      [{"id":"m1","type":"assistant","content":[
        {"type":"tool","name":"tell_main_chat","state":{"status":"completed","metadata":{"beside":"told","words":"Use blue."}}},
        {"type":"tool","name":"stop_main_chat","state":{"status":"completed","metadata":{"beside":"stopped"}}},
        {"type":"tool","name":"read","state":{"status":"completed","metadata":{}}}]}]
      """#)
    #expect(BesideAct.read(messages) == [.told("Use blue."), .stopped])
  }

  private func engine(refuse: String? = nil) -> WireFixture {
    WireFixture { request in
      if request.route == refuse { return .json(status: 400, body: #"{"name":"BadRequest","data":{"message":"no"}}"#) }
      if request.path.hasSuffix("/message") { return .json(status: 200, body: #"{"data":[{"id":"m9","type":"user","text":"Hello"}]}"#) }
      if request.path == "/api/agent" {
        return .json(status: 200, body: #"{"data":[{"id":"build","permissions":[{"action":"*","resource":"*","effect":"allow"}]}]}"#)
      }
      if request.path.hasPrefix("/api/session") {
        return .json(status: 200, body: #"{"data":{"id":"ses_side","title":"Shop page","projectID":"p","location":{"directory":"/w/shop"},"time":{"created":1,"updated":1}}}"#)
      }
      return .json(status: 200, body: #"{"data":[]}"#)
    }
  }

  @Test func itsRulesStandBeforeAnythingIsAsked() async throws {
    let wire = engine()
    defer { wire.close() }
    let side = try await OpenCodeClient.requestMakeBeside(wire.server, sessionID: "ses_main", named: "How far are you?")
    #expect(side.session.id == "ses_side" && side.since == "m9" && side.session.isBeside)
    let own = try #require(wire.requests.first { $0.method == "PATCH" })
    #expect(own.path == "/api/session/ses_side")
    let body = try JSONDecoder().decode(OpenCodeJSONValue.self, from: own.body)
    #expect(body.object?["title"] == .string("How far are you?"))
    #expect(body.object?["metadata"]?.object?["openrho/beside"]?.object?["sessionID"] == .string("ses_main"))
    guard case let .array(rules)? = body.object?["permissions"] else { Issue.record("no rules"); return }
    #expect(rules.first?.object?["effect"] == .string("deny"))
    #expect(wire.requests.contains { $0.route == "PUT /api/experimental/session/ses_side/instructions/entries/openrho.call.side" })
  }

  @Test func aCopyThatDidNotGetItsRulesGoesAgain() async throws {
    let wire = engine(refuse: "PATCH /api/session/ses_side")
    defer { wire.close() }
    await #expect(throws: OpenCodeClientError.self) {
      try await OpenCodeClient.requestMakeBeside(wire.server, sessionID: "ses_main", named: "How far?")
    }
    #expect(wire.requests.last { $0.method == "DELETE" }?.path == "/api/session/ses_side")
  }
}
