import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// One open terminal: its line, its place and the keys. The same as Android's TerminalConnectionTests.kt.
@MainActor
struct TerminalConnectionTests {
  private enum Step { case event(TerminalEvent), fail(OpenCodeClientError) }

  private final class Shown: TerminalConnection.Screen {
    nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
    var log: [String] = []
    func write(_ data: Data, isOld: Bool) { log.append((isOld ? "old " : "") + String(decoding: data, as: UTF8.self)) }
    func replace(_ data: Data, size: TerminalSize) { log.append("all \(size.cols)x\(size.rows) \(String(decoding: data, as: UTF8.self))") }
  }

  /// Each stream sends one answer's steps; an error in it breaks the line, else it stays open.
  private struct Computer {
    var answers = LockIsolated<[[Step]]>([])
    let places = LockIsolated<[Int64?]>([])
    let typed = LockIsolated<[String]>([])
    let refusals = LockIsolated<[OpenCodeClientError]>([])
    let order = LockIsolated<[String]>([])

    var client: TerminalsClient {
      var client = TerminalsClient.testValue
      client.stream = { [answers, places, order] _, _, _, after, hear throws(OpenCodeClientError) in
        places.withValue { $0.append(after) }
        order.withValue { $0.append("stream") }
        for step in answers.withValue({ $0.isEmpty ? [] : $0.removeFirst() }) {
          switch step {
          case let .event(event): await hear(event)
          case let .fail(error): throw error
          }
        }
        try? await Task.never()
        throw OpenCodeClientError(message: "let go")
      }
      client.type = { [typed, refusals] _, _, _, n, data, _ throws(OpenCodeClientError) in
        typed.withValue { $0.append("\(n) \(String(decoding: data, as: UTF8.self))") }
        if let refusal = refusals.withValue({ $0.isEmpty ? nil : $0.removeFirst() }) { throw refusal }
      }
      client.resize = { [order] _, _, _, size in order.withValue { $0.append("\(size.cols)x\(size.rows)") } }
      return client
    }
  }

  private let server = OpenCodeServer(url: "http://studio.invalid:4096", username: "u", password: "p")
  private let tile = Terminal(key: "tmux:claude-a", id: "pty_1", state: .working, lastSeq: 5)
  private let broken = OpenCodeClientError.unreachable(.interrupted)
  private func out(_ place: Int64, _ text: String) -> Step { .event(.output(place: place, Data(text.utf8))) }

  private func run(
    _ answers: [[Step]], size: TerminalSize? = nil,
    _ body: (TerminalConnection, Computer, Shown, TestClock<Duration>) async throws -> Void
  ) async rethrows {
    let computer = Computer(), shown = Shown(), clock = TestClock()
    computer.answers.setValue(answers)
    let connection = withDependencies {
      $0.terminalsClient = computer.client
      $0.continuousClock = clock
    } operation: { TerminalConnection(server: server, id: "pty_1") }
    connection.screen = shown
    if let size { connection.resize(size) }
    let running = Task { await connection.run() }
    await settle()
    try await body(connection, computer, shown, clock)
    running.cancel()
    await running.value
  }

  /// A busy Mac gives the other tasks their turn late, so a little real time goes by too.
  private func settle() async {
    for _ in 0..<20 {
      for _ in 0..<20 { await Task.yield() }
      try? await Task.sleep(for: .milliseconds(2))
    }
  }

  private func pass(_ clock: TestClock<Duration>, _ time: Duration) async {
    await clock.advance(by: time)
    await settle()
  }

  @Test func takesUpAgainWhereItBrokeAndMarksWhatWasSeen() async {
    var later = tile
    later.lastSeq = 8
    await run([
      [.event(.opened(tile)), .event(.screen(place: 3, TerminalSize(cols: 80, rows: 24), Data("abc".utf8))), out(5, "de"), out(6, "f"), .fail(broken)],
      [.event(.opened(later)), out(8, "gh"), out(9, "i")],
    ]) { connection, computer, shown, clock in
      #expect(shown.log == ["all 80x24 abc", "old de", "f"])
      #expect(connection.line == .broken)
      await pass(clock, .seconds(1))
      #expect(computer.places.value == [nil, 6])
      #expect(shown.log.suffix(2) == ["old gh", "i"])
      #expect(connection.line == .open)
    }
  }

  @Test func aLostAnswerIsSentAgainUnderTheSameNumberAndNothingIsTornOrDoubled() async {
    await run([[.event(.opened(tile))]]) { connection, computer, _, clock in
      computer.refusals.setValue([broken])
      connection.type(Data("l".utf8))
      await settle()
      connection.type(Data("s".utf8))
      connection.type(Data("\r".utf8))
      await pass(clock, .seconds(2))
      #expect(computer.typed.value == ["1 l", "1 l", "2 s\r"])
    }
  }

  @Test func aBusyProgramGetsTheSameNumberLater() async {
    await run([[.event(.opened(tile))]]) { connection, computer, _, clock in
      computer.refusals.setValue([OpenCodeClientError(message: "busy", statusCode: 429)])
      connection.type(Data("x".utf8))
      await settle()
      await pass(clock, .seconds(1))
      #expect(computer.typed.value == ["1 x", "1 x"])
    }
  }

  @Test func aLongPasteGoesInPieces() async {
    await run([[.event(.opened(tile))]]) { connection, computer, _, _ in
      let paste = String(repeating: "0123456789", count: 7_000)
      connection.type(Data(paste.utf8))
      await settle()
      #expect(computer.typed.value.map { $0.prefix(1) } == ["1", "2", "3"])
      #expect(computer.typed.value.map { $0.dropFirst(2) }.joined() == paste)
      #expect(computer.typed.value.allSatisfy { $0.count - 2 <= TerminalsClient.mostTyped })
    }
  }

  @Test(arguments: [
    (OpenCodeClientError(message: "", statusCode: 403, refusal: "terminals_off"), TerminalConnection.Reason.notAllowed),
    (OpenCodeClientError(message: "", statusCode: 404, refusal: "terminal_gone"), .gone),
    (OpenCodeClientError(message: "", statusCode: 409, refusal: "terminal_ended"), .ended),
    (OpenCodeClientError(message: "", statusCode: 404), .unsupported),
    (OpenCodeClientError(message: "", statusCode: 401), .signedOut),
  ])
  func eachNoSaysWhichOneAndIsNotAskedAgain(refusal: OpenCodeClientError, reason: TerminalConnection.Reason) async {
    await run([[.fail(refusal)]]) { connection, computer, _, clock in
      await pass(clock, .seconds(20))
      #expect(connection.line == .over(reason))
      #expect(computer.places.value.count == 1)
    }
  }

  @Test func theProgramEndsWithItsCode() async {
    var over = tile
    over.state = .stopped
    over.exitCode = 2
    await run([[.event(.opened(tile)), .event(.ended(over)), .fail(broken)]]) { connection, computer, _, clock in
      await pass(clock, .seconds(20))
      #expect(connection.line == .over(.ended, exitCode: 2))
      #expect(computer.places.value.count == 1)
    }
  }

  @Test func theSizeKnownBeforeGoesFirst() async {
    await run([[.event(.opened(tile))]], size: TerminalSize(cols: 45, rows: 50)) { _, computer, _, _ in
      #expect(computer.order.value.prefix(2) == ["45x50", "stream"])
    }
  }
}
