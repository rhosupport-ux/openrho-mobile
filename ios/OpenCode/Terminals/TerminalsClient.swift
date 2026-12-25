import Dependencies
import Foundation

// The engine's side is rho `packages/protocol/src/groups/terminals.ts`.

/// One of the person's own terminals on a computer, as its tile shows it.
nonisolated struct Terminal: Equatable, Sendable {
  nonisolated struct TmuxWindow: Equatable, Decodable, Sendable {
    var session: String
    var window: String
    var index: Int?
  }

  /// `quiet`: it runs and says nothing.
  nonisolated enum State: String, Sendable { case needsYou = "needs_you", working, quiet, done, stopped }

  /// Stays the same whether it is open or not.
  var key: String
  /// Only while OpenRho has it open.
  var id: String?
  var name: String?
  var title = ""
  var program = ""
  var folder = ""
  /// Nil is a state this app doesn't know yet.
  var state: State?
  /// The last lines on its screen, plain.
  var lines: [String] = []
  var tmux: TmuxWindow?
  var lastSeq: Int64?
  var exitCode: Int?
  /// The phones that have it open now.
  var phones: [String] = []
}

nonisolated extension Terminal: Decodable {
  private enum CodingKeys: String, CodingKey { case key, id, name, title, program, folder, state, lines, tmux, lastSeq, exitCode, phones }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    key = try values.decode(String.self, forKey: .key)
    id = try values.decodeIfPresent(String.self, forKey: .id)
    name = try values.decodeIfPresent(String.self, forKey: .name)
    title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
    program = try values.decodeIfPresent(String.self, forKey: .program) ?? ""
    folder = try values.decodeIfPresent(String.self, forKey: .folder) ?? ""
    state = try values.decodeIfPresent(String.self, forKey: .state).flatMap(State.init)
    lines = try values.decodeIfPresent([String].self, forKey: .lines) ?? []
    tmux = try values.decodeIfPresent(TmuxWindow.self, forKey: .tmux)
    lastSeq = try values.decodeIfPresent(Int64.self, forKey: .lastSeq)
    exitCode = try values.decodeIfPresent(Int.self, forKey: .exitCode)
    phones = try values.decodeIfPresent([String].self, forKey: .phones) ?? []
  }
}

nonisolated struct TerminalList: Equatable, Decodable, Sendable {
  /// `ready`, `missing` or `unsupported`.
  var tmux = ""
  var terminals: [Terminal] = []
}

/// What to open: a short name or a tmux window. Neither is the person's own shell.
nonisolated struct TerminalOpening: Equatable, Encodable, Sendable {
  nonisolated struct TmuxRef: Equatable, Encodable, Sendable {
    var session: String
    var window: String?
  }

  var name: String?
  var tmux: TmuxRef?
}

nonisolated struct TerminalSize: Equatable, Codable, Sendable {
  var cols: Int
  var rows: Int
}

/// What one open terminal says. A place is a count of the output's bytes; `output`'s is where it ends.
nonisolated enum TerminalEvent: Equatable, Sendable {
  /// Comes first. Output up to its `lastSeq` is old: a question the program asked in there was answered long ago.
  case opened(Terminal)
  case output(place: Int64, Data)
  /// Everything anew: the whole screen from the start, or as it stands in its new size.
  case screen(place: Int64, TerminalSize, Data)
  case changed(Terminal)
  case ended(Terminal)
}

/// The person's own terminals on a computer. Errors carry the engine's reason in `refusal`.
nonisolated struct TerminalsClient: Sendable {
  var list: @Sendable (_ server: OpenCodeServer) async throws(OpenCodeClientError) -> TerminalList
  /// The same one again when it is open already.
  var open: @Sendable (_ server: OpenCodeServer, _ opening: TerminalOpening) async throws(OpenCodeClientError) -> Terminal
  /// Output after `after`, or the whole screen first when that is nil, read no faster than `hear` takes it.
  /// Returns only by throwing: when the line breaks, or the computer says no.
  var stream: @Sendable (
    _ server: OpenCodeServer, _ id: String, _ viewer: String, _ after: Int64?, _ hear: @escaping @Sendable (TerminalEvent) async -> Void
  ) async throws(OpenCodeClientError) -> Void
  /// `n` counts up for each viewer; a number the computer has seen is not typed again.
  var type: @Sendable (
    _ server: OpenCodeServer, _ id: String, _ viewer: String, _ n: Int, _ data: Data, _ size: TerminalSize
  ) async throws(OpenCodeClientError) -> Void
  var resize: @Sendable (_ server: OpenCodeServer, _ id: String, _ viewer: String, _ size: TerminalSize) async throws(OpenCodeClientError) -> Void

  /// What the computer takes in one go.
  static let mostTyped = 32 * 1024
}

nonisolated extension TerminalsClient: DependencyKey {
  static let liveValue = Self(
    list: { server throws(OpenCodeClientError) in
      server.isOwnMachine ? try await SshTerminals.shared.list(server) : try await OpenCodeClient.requestTerminals(server)
    },
    open: { server, opening throws(OpenCodeClientError) in
      server.isOwnMachine ? try await SshTerminals.shared.open(server) : try await OpenCodeClient.requestOpenTerminal(server, opening)
    },
    stream: { server, id, viewer, after, hear throws(OpenCodeClientError) in
      if server.isOwnMachine { return try await SshTerminals.shared.stream(server, id, viewer, after, hear) }
      try await OpenCodeClient.streamTerminal(server, id: id, viewer: viewer, after: after, hear: hear)
    },
    type: { server, id, viewer, n, data, size throws(OpenCodeClientError) in
      if server.isOwnMachine { return try await SshTerminals.shared.type(viewer, data) }
      try await OpenCodeClient.requestType(server, id: id, viewer: viewer, n: n, data: data, size: size)
    },
    resize: { server, id, viewer, size throws(OpenCodeClientError) in
      if server.isOwnMachine { return try await SshTerminals.shared.resize(viewer, size) }
      try await OpenCodeClient.requestResizeTerminal(server, id: id, viewer: viewer, size: size)
    }
  )
  static let testValue = Self(
    list: { _ in TerminalList() },
    open: { _, _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "Not stood in for") },
    stream: { _, _, _, _, _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "Not stood in for") },
    type: { _, _, _, _, _, _ in }, resize: { _, _, _, _ in }
  )
}

nonisolated extension DependencyValues {
  var terminalsClient: TerminalsClient {
    get { self[TerminalsClient.self] }
    set { self[TerminalsClient.self] = newValue }
  }
}

extension OpenCodeClient {
  private nonisolated static let terminals = "/api/experimental/terminals"

  @concurrent
  static func requestTerminals(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> TerminalList {
    struct Answer: Decodable { var data: TerminalList }
    let answer: Answer = try await request(path: terminals, server: server)
    return answer.data
  }

  /// A second one of the same name or window is the first one again; a shell would start twice.
  @concurrent
  static func requestOpenTerminal(_ server: OpenCodeServer, _ opening: TerminalOpening) async throws(OpenCodeClientError) -> Terminal {
    struct Answer: Decodable { var data: Terminal }
    let isSameAgain = opening.name != nil || opening.tmux != nil
    let answer: Answer = try await request(
      path: "\(terminals)/open", method: "POST", body: encodedBody(opening), idempotency: isSameAgain ? .idempotent : .unsafe, server: server
    )
    return answer.data
  }

  @concurrent
  static func requestType(
    _ server: OpenCodeServer, id: String, viewer: String, n: Int, data: Data, size: TerminalSize
  ) async throws(OpenCodeClientError) {
    struct Typed: Encodable { var viewer: String; var n: Int; var data: Data; var cols: Int; var rows: Int }
    _ = try await perform(
      path: "\(terminals)/\(pathComponent(id))/input", method: "POST",
      body: encodedBody(Typed(viewer: viewer, n: n, data: data, cols: size.cols, rows: size.rows)), idempotency: .idempotent, server: server
    )
  }

  @concurrent
  static func requestResizeTerminal(_ server: OpenCodeServer, id: String, viewer: String, size: TerminalSize) async throws(OpenCodeClientError) {
    struct Resized: Encodable { var viewer: String; var cols: Int; var rows: Int }
    _ = try await perform(
      path: "\(terminals)/\(pathComponent(id))/resize", method: "POST",
      body: encodedBody(Resized(viewer: viewer, cols: size.cols, rows: size.rows)), idempotency: .idempotent, server: server
    )
  }

  /// One long answer.
  @concurrent
  static func streamTerminal(
    _ server: OpenCodeServer, id: String, viewer: String, after: Int64?, hear: @escaping @Sendable (TerminalEvent) async -> Void
  ) async throws(OpenCodeClientError) {
    @Dependency(\.serverLink) var link
    @Dependency(\.openCodeTransport) var sessions
    let target = await link.route(server)
    let path = "\(terminals)/\(pathComponent(id))/stream"
    let query = [URLQueryItem(name: "viewer", value: viewer)] + (after.map { [URLQueryItem(name: "after", value: "\($0)")] } ?? [])
    guard let url = target.endpoint(path: path, query: query) else {
      throw OpenCodeClientError(message: "Enter a valid HTTP or HTTPS server URL.")
    }
    var asked = URLRequest(url: url)
    asked.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    target.authorize(&asked)
    applyCapabilities(&asked)
    let request = asked, session = sessions.eventStream, sentAt = ContinuousClock.now
    let clock: any Clock<Duration> = NetworkRetry.clock ?? ContinuousClock()
    let watchdog = EventStreamWatchdog(clock: clock)
    let reading = Task {
      let (bytes, response) = try await session.bytes(for: request)
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      guard (200..<300).contains(status) else {
        var body = Data()
        for try await byte in bytes.prefix(64 * 1024) { body.append(byte) }
        throw OpenCodeClientError(message: "The server returned HTTP \(status).", statusCode: status, refusal: OpenCodeClientError.refusal(in: body))
      }
      ServerContact.shared.heard(from: server.persistenceID, at: response.url)
      // By line feeds alone: `lines` also breaks at the separators a title may hold.
      var line = Data()
      for try await byte in bytes {
        guard byte == 0x0A else {
          line.append(byte)
          guard line.count <= 16 * 1024 * 1024 else { throw OpenCodeClientError(message: "The terminal sent an oversized frame.") }
          continue
        }
        watchdog.noteLine()
        if line.starts(with: Data("data:".utf8)), let event = TerminalEvent(frame: line.dropFirst(5)) { await hear(event) }
        line.removeAll(keepingCapacity: true)
      }
    }
    watchdog.start { reading.cancel() }
    defer { watchdog.stop() }
    do {
      try await withTaskCancellationHandler { try await reading.value } onCancel: { reading.cancel() }
    } catch let error as OpenCodeClientError {
      throw error
    } catch {
      if watchdog.expiry != nil {
        link.noteTimeout()
        throw .unreachable(.timedOut)
      }
      let transport = TransportFailure(error, requestURL: url, contact: .shared)
      if transport != nil { link.requestFailed(server, target.url, sentAt) }
      throw transport.map(OpenCodeClientError.unreachable) ?? OpenCodeClientError(message: logDescription(error))
    }
    throw .unreachable(.interrupted)
  }
}

nonisolated extension TerminalEvent {
  /// Nil for a kind this app doesn't know.
  init?(frame: Data) {
    struct Frame: Decodable {
      var type: String
      var terminal: Terminal?
      var seq: Int64?
      var data: Data?
      var cols: Int?
      var rows: Int?
      var checkpoint: Data?
    }
    guard let frame = try? JSONDecoder().decode(Frame.self, from: frame) else { return nil }
    switch frame.type {
    case "pane": guard let terminal = frame.terminal else { return nil }; self = .opened(terminal)
    case "state": guard let terminal = frame.terminal else { return nil }; self = .changed(terminal)
    case "exit": guard let terminal = frame.terminal else { return nil }; self = .ended(terminal)
    case "output": guard let data = frame.data else { return nil }; self = .output(place: frame.seq ?? 0, data)
    case "reset", "resize":
      guard let data = frame.checkpoint, let cols = frame.cols, let rows = frame.rows else { return nil }
      self = .screen(place: frame.seq ?? 0, TerminalSize(cols: cols, rows: rows), data)
    default: return nil
    }
  }
}
