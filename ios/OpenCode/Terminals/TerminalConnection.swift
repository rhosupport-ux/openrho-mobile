import Dependencies
import Foundation
import Observation

/// One terminal on the screen: keeps its line up, takes up again where it broke, and types each key once and in order.
/// What runs there goes on without it.
@Observable
final class TerminalConnection {
  /// The terminal view.
  protocol Screen: AnyObject {
    /// `isOld`: seen before, so the view must not answer a question in it.
    func write(_ data: Data, isOld: Bool)
    /// Everything anew in `size`.
    func replace(_ data: Data, size: TerminalSize)
  }

  enum Line: Equatable {
    case connecting, open
    /// It broke and is tried again; typed keys wait.
    case broken
    case over(Reason, exitCode: Int? = nil)

    var isOver: Bool { if case .over = self { true } else { false } }
  }

  enum Reason: Equatable {
    /// The program ended.
    case ended
    /// The computer doesn't have it any more.
    case gone
    /// Terminals are switched off for this phone on the computer, or this phone sees single chats only.
    case notAllowed
    /// OpenRho on the computer predates terminals.
    case unsupported
    /// The sign-in for this computer is no longer good.
    case signedOut
  }

  private(set) var line = Line.connecting
  private(set) var terminal: Terminal?

  @ObservationIgnored weak var screen: (any Screen)?
  @ObservationIgnored @Dependency(\.terminalsClient) private var client
  @ObservationIgnored @Dependency(\.continuousClock) private var clock
  @ObservationIgnored private let server: OpenCodeServer
  @ObservationIgnored private let id: String
  @ObservationIgnored private let viewer = UUID().uuidString
  @ObservationIgnored private var typed = Data()
  @ObservationIgnored private let typing = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
  @ObservationIgnored private let sizing = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
  @ObservationIgnored private var size = TerminalSize(cols: 80, rows: 24)
  @ObservationIgnored private var isSizeKnown = false
  @ObservationIgnored private var drawn: Int64?
  @ObservationIgnored private var old: Int64 = 0
  @ObservationIgnored private var wait = firstWait

  private static let firstWait = Duration.milliseconds(250)

  init(server: OpenCodeServer, id: String) {
    self.server = server
    self.id = id
  }

  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor

  /// Never waits: the keys go out one request after the other.
  func type(_ data: Data) {
    typed.append(data)
    typing.continuation.yield()
  }

  func resize(_ size: TerminalSize) {
    guard !isSizeKnown || size != self.size else { return }
    isSizeKnown = true
    self.size = size
    sizing.continuation.yield()
  }

  /// Runs until the terminal is over or the caller lets go. A size given before goes first, so the screen comes in it.
  func run() async {
    if isSizeKnown { try? await client.resize(server, id, viewer, size) }
    async let keys: Void = send()
    async let sizes: Void = tellSizes()
    await read()
    typing.continuation.finish()
    sizing.continuation.finish()
    _ = await (keys, sizes)
  }

  private func tellSizes() async {
    for await _ in sizing.stream { try? await client.resize(server, id, viewer, size) }
  }

  private func read() async {
    while !Task.isCancelled {
      do throws(OpenCodeClientError) {
        try await client.stream(server, id, viewer, drawn) { [weak self] in await self?.hear($0) }
      } catch {
        if line.isOver || Task.isCancelled { return }
        if let reason = Self.reason(error) {
          line = .over(reason)
          return
        }
      }
      if line.isOver || Task.isCancelled { return }
      line = .broken
      let pause = wait
      wait = min(wait * 2, .seconds(5))
      try? await clock.sleep(for: pause)
    }
  }

  private func hear(_ event: TerminalEvent) {
    switch event {
    case let .opened(terminal):
      wait = Self.firstWait
      old = terminal.lastSeq ?? 0
      self.terminal = terminal
      line = .open
      typing.continuation.yield()
      sizing.continuation.yield()
    case let .output(place, data):
      screen?.write(data, isOld: place <= old)
      drawn = place
    case let .screen(place, size, data):
      screen?.replace(data, size: size)
      drawn = place
    case let .changed(terminal): self.terminal = terminal
    case let .ended(terminal):
      self.terminal = terminal
      line = .over(.ended, exitCode: terminal.exitCode)
    }
  }

  /// One request at a time, each with everything typed meanwhile. A lost answer is sent again under the same number.
  private func send() async {
    var n = 0
    var signals = typing.stream.makeAsyncIterator()
    while await signals.next() != nil {
      while !typed.isEmpty {
        let next = Data(typed.prefix(TerminalsClient.mostTyped))
        typed.removeFirst(next.count)
        n += 1
        while await !sent(n, next) {
          if Task.isCancelled || line.isOver { return }
          // Taken up again at once when the line is back.
          if line == .open {
            try? await clock.sleep(for: .milliseconds(500))
          } else if await signals.next() == nil {
            return
          }
        }
      }
    }
  }

  /// False when the same must be sent again.
  private func sent(_ n: Int, _ data: Data) async -> Bool {
    do throws(OpenCodeClientError) {
      try await client.type(server, id, viewer, n, data, size)
      return true
    } catch {
      // The reader says that it's over; a refusal of these very bytes would be the same again.
      return error.statusCode != nil && !error.isRetryableWaitError
    }
  }

  private static func reason(_ error: OpenCodeClientError) -> Reason? {
    switch (error.refusal, error.statusCode) {
    case ("terminal_gone", _): .gone
    case ("terminal_ended", _): .ended
    case ("terminals_off", _), (_, 403): .notAllowed
    case (_, 401): .signedOut
    case (_, 404): .unsupported
    default: nil
    }
  }
}
