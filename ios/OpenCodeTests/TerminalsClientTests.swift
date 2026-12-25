import ComposableArchitecture
import Foundation
import Synchronization
import Testing
@testable import OpenCode

/// The person's own terminals on the wire (rho `packages/protocol/src/groups/terminals.ts`). The same as Android's TerminalsClientTests.kt.
struct TerminalsClientTests {
  private let client = TerminalsClient.liveValue
  nonisolated private static let tile = #"{"key":"tmux:claude-a","id":"pty_1","name":"claude-a","title":"claude","program":"claude","folder":"/work/shop","state":"needs_you","stateAt":1766671200000,"lines":["one","two"],"cols":120,"rows":40,"tmux":{"session":"claude-a","window":"main","index":0},"lastSeq":8,"phones":[],"more":1}"#

  private func heard(_ fixture: WireFixture, after: Int64?) async -> (events: [TerminalEvent], end: OpenCodeClientError?) {
    let events = LockIsolated<[TerminalEvent]>([])
    do throws(OpenCodeClientError) {
      try await client.stream(fixture.server, "pty_1", "me", after) { event in events.withValue { $0.append(event) } }
      return (events.value, nil)
    } catch {
      return (events.value, error)
    }
  }

  @Test func theListWithItsSigns() async throws {
    let fixture = WireFixture { _ in
      .json(status: 200, body: #"{"data":{"tmux":"ready","terminals":[\#(Self.tile),{"key":"x","title":"t","program":"p","folder":"/","state":"asleep","stateAt":1,"lines":[],"cols":80,"rows":24,"phones":["Pixel"]}]}}"#)
    }
    defer { fixture.close() }
    let list = try await client.list(fixture.server)
    #expect(list.tmux == "ready")
    #expect(list.terminals.map(\.state) == [.needsYou, nil])
    #expect(list.terminals.first?.lines == ["one", "two"])
    #expect(fixture.requests.map(\.route) == ["GET /api/experimental/terminals"])
  }

  @Test func theStreamIsReadToTheByte() async throws {
    let torn = Data([0xF0, 0x9F]), text = torn.base64EncodedString()
    // A title may hold what Unicode calls a line separator.
    let title = Self.tile.replacingOccurrences(of: #""title":"claude""#, with: "\"title\":\"a\u{2028}b\"")
    let body = "event: pane\ndata: {\"type\":\"pane\",\"terminal\":\(title)}\n\n"
      + "event: reset\ndata: {\"type\":\"reset\",\"seq\":6,\"cols\":120,\"rows\":40,\"checkpoint\":\"\(text)\"}\n\n: heartbeat\n\n"
      + "event: output\ndata: {\"type\":\"output\",\"seq\":8,\"data\":\"\(text)\"}\n\n"
      + "event: news\ndata: {\"type\":\"news\"}\n\n"
    let fixture = WireFixture { _ in .json(status: 200, body: body) }
    defer { fixture.close() }

    let (events, end) = await heard(fixture, after: 4)

    try #require(events.count == 3)
    guard case let .opened(terminal) = events[0] else { Issue.record("the terminal comes first"); return }
    #expect(terminal.title == "a\u{2028}b")
    #expect(terminal.lastSeq == 8)
    #expect(events[1] == .screen(place: 6, TerminalSize(cols: 120, rows: 40), torn))
    #expect(events[2] == .output(place: 8, torn))
    // A stream that simply stops is a broken line, tried again.
    #expect(end?.transport == .interrupted)
    let request = try #require(fixture.requests.first)
    #expect(request.route == "GET /api/experimental/terminals/pty_1/stream")
    #expect(request.queryValue("viewer") == "me")
    #expect(request.queryValue("after") == "4")
  }

  @Test func aRefusedStreamSaysWhy() async throws {
    let fixture = WireFixture { _ in .json(status: 403, body: #"{"_tag":"TerminalsOffError","kind":"terminals_off","message":"off"}"#) }
    defer { fixture.close() }
    let (events, end) = await heard(fixture, after: nil)
    #expect(events.isEmpty)
    #expect(end?.refusal == "terminals_off")
    #expect(end?.statusCode == 403)
    #expect(try #require(fixture.requests.first).queryValue("after") == nil)
  }

  @Test func typingCarriesItsNumberAndSize() async throws {
    let fixture = WireFixture { _ in .status(204) }
    defer { fixture.close() }
    try await client.type(fixture.server, "pty_1", "me", 7, Data("é".utf8), TerminalSize(cols: 50, rows: 20))
    let request = try #require(fixture.requests.first)
    #expect(request.route == "POST /api/experimental/terminals/pty_1/input")
    #expect(try request.json() == ["viewer": "me", "n": 7, "data": "w6k=", "cols": 50, "rows": 20] as NSDictionary)
  }

  @Test func aShellIsNeverStartedTwice() async throws {
    for (opening, isAskedAgain) in [(TerminalOpening(), false), (TerminalOpening(name: "claude-a"), true)] {
      let fixture = WireFixture { _ in .status(502) }
      defer { fixture.close() }
      var quick = RetryPolicy.request
      quick.baseDelay = .milliseconds(1)
      quick.maxDelay = .milliseconds(1)
      await NetworkRetry.$policy.withValue(quick) {
        await NetworkRetry.$clock.withValue(ContinuousClock()) { _ = try? await client.open(fixture.server, opening) }
      }
      #expect((fixture.requests.count > 1) == isAskedAgain)
    }
  }
}
