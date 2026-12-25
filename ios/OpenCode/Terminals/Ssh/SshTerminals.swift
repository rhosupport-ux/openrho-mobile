import Dependencies
import Foundation
import NIOConcurrencyHelpers
import NIOSSH
import Sharing

/// The same questions as `TerminalsClient`, put to a machine without OpenRho by ssh and its tmux.
/// Android: SshTerminals.kt.
actor SshTerminals {
  static let shared = SshTerminals()

  /// The reasons an `OpenCodeClientError` gives as `refusal`. Its message is the fingerprint, or the line for this iPhone's key.
  nonisolated enum Refusal {
    static let newServer = "ssh_new_server"
    static let changedServer = "ssh_changed_server"
    static let keyNotThere = "ssh_key_not_there"
  }

  private struct Held {
    var line: Task<SshLine, any Error>?
    var leaving: Task<Void, Never>?
    var shells = 0
  }

  private var held: [String: Held] = [:]
  private var shells: [String: SshShell] = [:]
  private var sizes: [String: TerminalSize] = [:]

  func list(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> TerminalList {
    guard let list = SshScripts.listing(try await ask(server, SshScripts.list)) else { throw OpenCodeClientError(message: "", statusCode: 500) }
    return list
  }

  /// A window of its own in tmux, which goes on without the phone; without tmux a shell that ends with the line.
  func open(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> Terminal {
    let said = try await ask(server, SshScripts.newWindow)
    if let made = SshScripts.opened(said) { return made }
    guard said.hasPrefix("missing") else { throw OpenCodeClientError(message: "", statusCode: 500) }
    let id = "shell:\(UUID().uuidString)"
    return Terminal(key: id, id: id, title: "\(server.username)@\(server.host)")
  }

  func stream(
    _ server: OpenCodeServer, _ id: String, _ viewer: String, _ after: Int64?, _ hear: @escaping @Sendable (TerminalEvent) async -> Void
  ) async throws(OpenCodeClientError) {
    let size = sizes[viewer] ?? TerminalSize(cols: 80, rows: 24)
    let gone = OpenCodeClientError(message: "", statusCode: 409, refusal: "terminal_gone")
    let command: String?
    if id.hasPrefix("tmux:") {
      guard let script = SshScripts.attach(String(id.split(separator: ":").last ?? ""), viewer: viewer, size) else { throw gone }
      command = SshScripts.command(script)
    } else {
      // A plain shell ended with the line it ran on.
      guard after == nil else { throw gone }
      command = nil
    }
    let shell = try await reaching { try await self.line(server).shell(command, cols: size.cols, rows: size.rows) }
    shells[viewer] = shell
    count(server, 1)
    defer {
      shells[viewer] = nil
      count(server, -1)
    }
    var terminal = Terminal(key: id, id: id)
    await hear(.opened(terminal))
    let place = NIOLockedValueBox(after ?? 0)
    // tmux draws everything anew.
    if let after { await hear(.screen(place: after, size, Data())) }
    try await reaching {
      try await shell.hear { part in
        let end = place.withLockedValue {
          $0 += Int64(part.count)
          return $0
        }
        await hear(.output(place: end, part))
      }
    }
    switch shell.exitCode {
    case nil: throw .unreachable(.interrupted)
    case SshScripts.gone: throw gone
    case let code:
      terminal.exitCode = code
      await hear(.ended(terminal))
      throw .unreachable(.interrupted)
    }
  }

  func type(_ viewer: String, _ data: Data) async throws(OpenCodeClientError) {
    guard let shell = shells[viewer] else { throw .unreachable(.interrupted) }
    try await reaching { try await shell.type(data) }
  }

  func resize(_ viewer: String, _ size: TerminalSize) async throws(OpenCodeClientError) {
    sizes[viewer] = size
    guard let shell = shells[viewer] else { return }
    try await reaching { try await shell.resize(cols: size.cols, rows: size.rows) }
  }

  private func ask(_ server: OpenCodeServer, _ script: String) async throws(OpenCodeClientError) -> String {
    let line = try await reaching { try await self.line(server) }
    do { return try await line.run(SshScripts.command(script)) } catch {
      // A line that takes no more questions is as good as broken.
      line.close()
      throw .unreachable(.interrupted)
    }
  }

  private func reaching<T: Sendable>(_ action: @Sendable () async throws -> T) async throws(OpenCodeClientError) -> T {
    do { return try await action() } catch {
      throw error as? OpenCodeClientError ?? .unreachable(.interrupted)
    }
  }

  /// One line for all of a machine's terminals, kept a while after the last question.
  private func line(_ server: OpenCodeServer) async throws -> SshLine {
    let id = server.persistenceID
    // Looked up each time: a machine taken away or never trusted gets nothing.
    @Shared(.ownMachines) var machines
    guard let machine = machines.first(where: { $0.id == id }) else {
      throw OpenCodeClientError(message: "", statusCode: 409, refusal: "terminal_gone")
    }
    leaveLater(id)
    if let line = try? await held[id]?.line?.value, line.isUp { return line }
    @Dependency(\.keychainStorage) var keychain
    @Shared(.givenKeys) var givenKeys
    let given = givenKeys[id]
    let opening = Task { [address = machine.address, trusted = machine.fingerprints] in
      let key = try given.flatMap { try? GivenKey.read($0) } ?? PhoneKey.load(from: keychain)
      do { return try await SshLine.open(address, key: key, trusted: trusted) } catch let refusal as SshRefusal {
        throw Self.error(refusal, key)
      }
    }
    held[id, default: Held()].line = opening
    return try await opening.value
  }

  private static func error(_ refusal: SshRefusal, _ key: NIOSSHPrivateKey) -> OpenCodeClientError {
    switch refusal {
    case let .newServer(fingerprint): OpenCodeClientError(message: fingerprint, statusCode: 403, refusal: Refusal.newServer)
    case let .changedServer(fingerprint): OpenCodeClientError(message: fingerprint, statusCode: 403, refusal: Refusal.changedServer)
    case .keyNotThere: OpenCodeClientError(message: PhoneKey.line(key), statusCode: 403, refusal: Refusal.keyNotThere)
    case .unreachable: .unreachable(.interrupted)
    }
  }

  private func count(_ server: OpenCodeServer, _ more: Int) {
    held[server.persistenceID, default: Held()].shells += more
    leaveLater(server.persistenceID)
  }

  private func leaveLater(_ id: String) {
    held[id]?.leaving?.cancel()
    held[id, default: Held()].leaving = Task {
      guard (try? await Task.sleep(for: .seconds(120))) != nil else { return }
      await leave(id)
    }
  }

  private func leave(_ id: String) async {
    guard let machine = held[id], machine.shells == 0 else { return }
    held[id] = nil
    try? await machine.line?.value.close()
  }
}
