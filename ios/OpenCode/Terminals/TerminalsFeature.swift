import ComposableArchitecture
import Foundation

/// The person's own terminals on every saved computer, and the one that is open. The same as Android's TerminalsFeature.kt.
/// Its conformance is written out: the macro’s one is a circular reference to the compiler here.
struct TerminalsFeature: Reducer {
  @ObservableState
  struct State: Equatable {
    /// The computer in use first.
    var computers: [Computer]
    var lock: Lock = .shut
    /// Which tile is being opened, by `Tile.id`; a computer's own id for its New Terminal.
    var opening: String?
    var trouble: String?
    var shell: Tile?
    /// Opens as soon as its computer has listed it.
    var wanted: TerminalsDoor.Wanted?
    /// Off: the phone’s own lock is enough, and it is not asked for again here.
    @Shared(.terminalsAskForLock) var asksForLock
    var isOnScreen = false
    var isSceneActive = true

    init(current: OpenCodeServer?, saved: [OpenCodeServer]) {
      let inUse = saved.filter { $0.persistenceID == current?.persistenceID }
      let others = saved.filter { $0.persistenceID != current?.persistenceID }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
      computers = (inUse + others).map { Computer(server: $0) }
    }

    var isWatching: Bool { isOnScreen && isSceneActive && lock == .open && shell == nil }

    /// Every terminal there is, in the order of the page: a swipe goes along it.
    var tiles: [Tile] { computers.flatMap { computer in computer.terminals.map { Tile(server: computer.server, terminal: $0) } } }
  }

  struct Computer: Equatable, Identifiable, Sendable {
    var server: OpenCodeServer
    var reach: Reach = .waiting
    var terminals: [Terminal] = []

    var id: String { server.persistenceID }
    /// As a notification and the Shortcuts app name it.
    var key: String { SessionDirectory.serverKey(for: server.persistenceID) }

    fileprivate mutating func hear(_ listing: Result<TerminalList, OpenCodeClientError>) {
      switch listing {
      case let .success(list):
        reach = .here
        terminals = list.terminals
      case let .failure(error):
        reach = switch error.statusCode {
        case 401: .signInFailed
        case 403: .notAllowed
        case 404: .unsupported
        default: .off
        }
        // One lost answer is not a computer that went away: its tiles stay to read.
        if reach != .off { terminals = [] }
      }
    }
  }

  enum Reach: Equatable, Sendable {
    case waiting, here, off, notAllowed, unsupported, signInFailed

    /// Nil while it is waited for and when it is there.
    var words: String? {
      switch self {
      case .waiting, .here: nil
      case .off: "This computer doesn’t answer. It may be asleep or offline."
      case .notAllowed: "Terminals are off for this iPhone. Turn them on in OpenRho on the computer."
      case .unsupported: "Update OpenRho on this computer to open its terminals here."
      case .signInFailed: "The sign-in for this computer no longer works. Connect it again."
      }
    }
  }

  /// `noLock`: the phone has no passcode, and without one nobody gets in here.
  enum Lock: Equatable, Sendable { case shut, asking, open, noLock }

  struct Tile: Equatable, Identifiable, Sendable {
    var server: OpenCodeServer
    var terminal: Terminal

    var id: String { "\(server.persistenceID) \(terminal.key)" }
  }

  @CasePathable
  enum Action: Equatable {
    case task
    case disappeared
    case sceneChanged(isActive: Bool)
    case unlockTapped
    case lockAnswered(PhoneLock.Answer)
    case listed(computerID: String, Result<TerminalList, OpenCodeClientError>)
    case tileTapped(String)
    case newTapped(computerID: String)
    /// From a notification or an icon on the Home Screen.
    case wantedFromOutside(TerminalsDoor.Wanted)
    case opened(Tile)
    case openFailed(OpenCodeClientError)
    /// 1 is the next one, -1 the one before.
    case swiped(Int)
    case shellClosed
    case troubleSeen
    case asksForLockChanged(Bool)
  }

  nonisolated private enum CancelID: Hashable, Sendable { case watch, open }

  @Dependency(\.terminalsClient) private var client
  @Dependency(\.phoneLock) private var phoneLock
  @Dependency(\.continuousClock) private var clock
  @Dependency(\.date) private var date

  /// Asked again after an hour.
  private static let staysOpen: TimeInterval = 60 * 60

  @ReducerBuilder<State, Action>
  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        state.isOnScreen = true
        forgetComputersTakenAway(state)
        return enter(&state)

      case .disappeared:
        state.isOnScreen = false
        return watch(state)

      case let .sceneChanged(isActive):
        guard isActive != state.isSceneActive else { return .none }
        state.isSceneActive = isActive
        guard isActive, state.isOnScreen, state.lock == .open, !isFresh else { return watch(state) }
        state.shell = nil
        state.opening = nil
        return .merge(.cancel(id: CancelID.watch), .cancel(id: CancelID.open), ask(&state))

      case .unlockTapped:
        return ask(&state)

      case let .lockAnswered(answer):
        switch answer {
        case .opened:
          @Shared(.terminalsOpenedAt) var openedAt
          $openedAt.withLock { $0 = date.now }
          state.lock = .open
          return watch(state)
        case .stayedShut: state.lock = .shut
        case .noLock: state.lock = .noLock
        }
        return .none

      case let .listed(id, listing):
        guard let index = state.computers.firstIndex(where: { $0.id == id }) else { return .none }
        state.computers[index].hear(listing)
        remember(state.computers[index])
        return found(&state, state.computers[index])

      case let .wantedFromOutside(wanted):
        if let shell = state.shell, shell.terminal.key == wanted.key, SessionDirectory.serverKey(for: shell.server.persistenceID) == wanted.server {
          return .none
        }
        state.shell = nil
        state.opening = nil
        let isKnown = state.computers.contains { $0.key == wanted.server }
        state.wanted = isKnown ? wanted : nil
        state.trouble = isKnown ? nil : Self.gone
        return .merge(.cancel(id: CancelID.open), watch(state))

      case let .tileTapped(id):
        guard let tile = state.tiles.first(where: { $0.id == id }) else { return .none }
        state.wanted = nil
        return open(&state, tile.server, tile.terminal)

      case let .newTapped(id):
        guard let computer = state.computers.first(where: { $0.id == id }) else { return .none }
        state.wanted = nil
        return open(&state, computer.server, nil)

      case let .opened(tile):
        guard state.opening != nil else { return .none }
        state.opening = nil
        state.shell = tile
        return watch(state)

      case let .openFailed(error):
        state.opening = nil
        state.trouble = Self.words(error)
        return .none

      case let .swiped(step):
        let tiles = state.tiles
        guard tiles.count > 1, let here = tiles.firstIndex(where: { $0.id == state.shell?.id }) else { return .none }
        let next = tiles[(here + step + tiles.count) % tiles.count]
        return open(&state, next.server, next.terminal)

      case .shellClosed:
        state.shell = nil
        state.opening = nil
        return .merge(.cancel(id: CancelID.open), watch(state))

      case .troubleSeen:
        state.trouble = nil
        return .none

      // Only from the open page, so whoever turns it off has passed the lock.
      case let .asksForLockChanged(asks):
        guard state.lock == .open else { return .none }
        state.$asksForLock.withLock { $0 = asks }
        return .none
      }
    }
  }

  private var isFresh: Bool {
    @Shared(.terminalsAskForLock) var asksForLock
    guard asksForLock else { return true }
    @Shared(.terminalsOpenedAt) var openedAt
    guard let since = openedAt.map(date.now.timeIntervalSince) else { return false }
    return (0..<Self.staysOpen).contains(since)
  }

  private func enter(_ state: inout State) -> Effect<Action> {
    if state.lock == .asking { return .none }
    if isFresh { state.lock = .open }
    return state.lock == .open ? watch(state) : ask(&state)
  }

  private func ask(_ state: inout State) -> Effect<Action> {
    state.lock = .asking
    return .run { [phoneLock] send in
      await send(.lockAnswered(phoneLock.open("A terminal can do everything you can do on that computer.")))
    }
  }

  /// Asks each computer by itself, so a sleeping one holds up nobody.
  private func watch(_ state: State) -> Effect<Action> {
    guard state.isWatching else { return .cancel(id: CancelID.watch) }
    return .merge(state.computers.map { computer in
      .run { [client, clock] send in
        while !Task.isCancelled {
          let listing: Result<TerminalList, OpenCodeClientError>
          do throws(OpenCodeClientError) { listing = .success(try await client.list(computer.server)) } catch { listing = .failure(error) }
          await send(.listed(computerID: computer.id, listing))
          try await clock.sleep(for: .seconds(3))
        }
      }
    })
    .cancellable(id: CancelID.watch, cancelInFlight: true)
  }

  /// The wanted one, once its computer has answered.
  private func found(_ state: inout State, _ computer: Computer) -> Effect<Action> {
    guard let wanted = state.wanted, wanted.server == computer.key else { return .none }
    state.wanted = nil
    // Its own words stand under its name.
    guard computer.reach == .here else { return .none }
    guard let terminal = computer.terminals.first(where: { $0.key == wanted.key }) else {
      state.trouble = Self.gone
      return .none
    }
    return open(&state, computer.server, terminal)
  }

  /// For the Shortcuts app, which asks while this page is shut.
  private func remember(_ computer: Computer) {
    guard computer.reach == .here else { return }
    @Shared(.knownTerminals) var known
    let names = Dictionary(computer.terminals.map { (ScopedID(serverKey: computer.key, id: $0.key).rawValue, $0.displayName) }) { first, _ in first }
    let next = known.filter { !$0.key.hasPrefix("\(computer.key):") }.merging(names) { _, new in new }
    if next != known { $known.withLock { $0 = next } }
  }

  private func forgetComputersTakenAway(_ state: State) {
    let keys = Set(state.computers.map(\.key))
    @Shared(.knownTerminals) var known
    let next = known.filter { name in ScopedID(name.key).map { keys.contains($0.serverKey) } ?? false }
    if next != known { $known.withLock { $0 = next } }
  }

  /// Nil opens the person's own shell.
  private func open(_ state: inout State, _ server: OpenCodeServer, _ terminal: Terminal?) -> Effect<Action> {
    guard state.lock == .open else { return .none }
    let id = terminal.map { Tile(server: server, terminal: $0).id } ?? server.persistenceID
    guard state.opening != id else { return .none }
    if let terminal, terminal.id != nil {
      state.opening = nil
      state.trouble = nil
      state.shell = Tile(server: server, terminal: terminal)
      return .merge(.cancel(id: CancelID.open), watch(state))
    }
    let opening: TerminalOpening
    if let name = terminal?.name {
      opening = TerminalOpening(name: name)
    } else if let window = terminal?.tmux {
      opening = TerminalOpening(tmux: .init(session: window.session, window: window.index.map(String.init) ?? window.window))
    } else if terminal == nil {
      opening = TerminalOpening()
    } else {
      return .none
    }
    state.opening = id
    state.trouble = nil
    return .run { [client] send in
      do throws(OpenCodeClientError) {
        let terminal = try await client.open(server, opening)
        await send(.opened(Tile(server: server, terminal: terminal)))
      } catch {
        await send(.openFailed(error))
      }
    }
    .cancellable(id: CancelID.open, cancelInFlight: true)
  }

  private static let gone = "This terminal is gone."

  static func words(_ error: OpenCodeClientError) -> String {
    switch error.refusal {
    case "tmux_missing": "tmux isn’t installed on this computer, so this one can’t open."
    case "terminal_gone", "terminal_ended": gone
    case "folder_missing": "Its folder no longer exists on the computer."
    case "terminals_off": Reach.notAllowed.words ?? error.message
    default: (error.statusCode ?? 0) >= 500 ? "The computer couldn’t open it. Try again." : error.message
    }
  }
}

extension SharedKey where Self == AppStorageKey<Bool>.Default {
  static var terminalsAskForLock: Self { Self[.appStorage("terminals-ask-for-lock"), default: true] }
}

extension SharedKey where Self == AppStorageKey<Date?> {
  /// When the phone's lock last opened the terminals.
  static var terminalsOpenedAt: Self { .appStorage("terminals-opened-at") }
}
