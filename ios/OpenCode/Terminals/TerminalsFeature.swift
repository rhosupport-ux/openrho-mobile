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

    init(current: OpenCodeServer?, saved: [OpenCodeServer], machines: [OwnMachine] = []) {
      let inUse = saved.filter { $0.persistenceID == current?.persistenceID }
      let others = (saved.filter { $0.persistenceID != current?.persistenceID }.map { Computer(server: $0) } + machines.map(Computer.init))
        .sorted { $0.server.displayName.localizedCaseInsensitiveCompare($1.server.displayName) == .orderedAscending }
      computers = inUse.map { Computer(server: $0) } + others
    }

    var isWatching: Bool { isOnScreen && isSceneActive && lock == .open && shell == nil }

    /// Every terminal there is, in the order of the page: a swipe goes along it.
    var tiles: [Tile] { computers.flatMap { computer in computer.terminals.map { Tile(server: computer.server, terminal: $0) } } }
  }

  struct Computer: Equatable, Identifiable, Sendable {
    var server: OpenCodeServer
    var reach: Reach = .waiting
    var terminals: [Terminal] = []
    var hasTmux = true
    /// A fingerprint, or the line for this iPhone’s key: what the words of an ssh `reach` speak of.
    var detail: String?
    /// Of a server bought with the account.
    var boughtID: String?

    var isBought: Bool { boughtID != nil }

    init(server: OpenCodeServer) { self.server = server }

    init(_ machine: OwnMachine) {
      self.init(server: machine.server)
      boughtID = machine.boughtID
    }

    var id: String { server.persistenceID }
    /// As a notification and the Shortcuts app name it.
    var key: String { SessionDirectory.serverKey(for: server.persistenceID) }

    fileprivate mutating func hear(_ listing: Result<TerminalList, OpenCodeClientError>) {
      switch listing {
      case let .success(list):
        reach = .here
        terminals = list.terminals
        hasTmux = list.tmux != "missing"
        detail = nil
      case let .failure(error):
        if let atTheDoor = Reach(atTheDoor: error) {
          (reach, detail, terminals) = (atTheDoor, error.message, [])
          return
        }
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

  nonisolated enum Reach: Equatable, Sendable {
    case waiting, here, off, notAllowed, unsupported, signInFailed
    /// By ssh, never seen before: nothing goes there until the person said yes to its fingerprint.
    case newServer
    /// By ssh, and not the one the person said yes to. There is no way past it.
    case changedServer
    /// By ssh, and it doesn’t know this iPhone’s key yet.
    case keyNotThere
    /// A bought server: the account is putting this iPhone’s key there.
    case lettingIn, notLetIn
    /// The account holds as many keys as it can.
    case tooManyKeys
    /// A bought server whose OpenRho can’t take a phone’s key yet.
    case serverTooOld

    nonisolated init?(atTheDoor error: OpenCodeClientError) {
      switch error.refusal {
      case SshTerminals.Refusal.newServer: self = .newServer
      case SshTerminals.Refusal.changedServer: self = .changedServer
      case SshTerminals.Refusal.keyNotThere: self = .keyNotThere
      default: return nil
      }
    }

    /// Asked again only when the person says so: a server shuts out whoever keeps failing at its door.
    var waitsForPerson: Bool {
      switch self {
      case .newServer, .changedServer, .keyNotThere, .lettingIn, .notLetIn, .tooManyKeys, .serverTooOld: true
      case .waiting, .here, .off, .notAllowed, .unsupported, .signInFailed: false
      }
    }

    /// Nil while it is waited for and when it is there.
    var words: String? {
      switch self {
      case .waiting, .here: nil
      case .off: "This computer doesn’t answer. It may be asleep or offline."
      case .notAllowed: "Terminals are off for this iPhone. Turn them on in OpenRho on the computer."
      case .unsupported: "Update OpenRho on this computer to open its terminals here."
      case .signInFailed: "The sign-in for this computer no longer works. Connect it again."
      case .newServer:
        "First time here. Whoever answers at this address shows the fingerprint below. If you can, compare it with the one your computer or provider gives. From then on only this one is let in."
      case .changedServer:
        "Stopped: another computer answers at this address than the one you trusted. Nothing was sent to it. It may have been set up anew, or someone stands in between. If you know why, remove it here and add it again. It shows this fingerprint now:"
      case .keyNotThere:
        "This computer doesn’t know your iPhone yet. Run this line once in a terminal on it, signed in as the same user. It adds this iPhone’s key and changes nothing else."
      case .lettingIn: "Letting this iPhone in…"
      case .notLetIn: "This server hasn’t let your iPhone in yet. It may be off or still starting."
      case .serverTooOld: "This server can’t take a phone’s key yet. Update OpenRho on it, then try again."
      case .tooManyKeys: "Your account already holds as many keys as it can. Remove one on your account page, then try again."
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
    /// A nil key: this iPhone's own.
    case machineAdded(OwnMachine, BroughtKey? = nil)
    /// Yes to the fingerprint that was on the screen.
    case machineTrusted(computerID: String, fingerprint: String)
    case machineRemoved(computerID: String)
    case askAgainTapped(computerID: String)
    case serversRead([RhobearServer])
    /// How a bought server answered with this iPhone’s key on it.
    case letIn(computerID: String, Result<TerminalList, OpenCodeClientError>)
    case letInFailed(computerID: String, Reach)
  }

  nonisolated private enum CancelID: Hashable, Sendable { case watch, open, servers, letIn(String) }

  @Dependency(\.terminalsClient) private var client
  @Dependency(\.phoneLock) private var phoneLock
  @Dependency(\.continuousClock) private var clock
  @Dependency(\.date) private var date
  @Dependency(\.rhobearAccount) private var cloud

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
          return entered(&state)
        case .stayedShut: state.lock = .shut
        case .noLock: state.lock = .noLock
        }
        return .none

      case let .listed(id, listing):
        guard let index = state.computers.firstIndex(where: { $0.id == id }) else { return .none }
        if case let .failure(error) = listing, Reach(atTheDoor: error) == .keyNotThere, let letsIn = letIn(&state, index, error) { return letsIn }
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

      case let .machineAdded(machine, key):
        guard state.lock == .open else { return .none }
        @Shared(.ownMachines) var machines
        @Shared(.givenKeys) var givenKeys
        $givenKeys.withLock { $0[machine.id] = key?.text }
        if !machines.contains(where: { $0.id == machine.id }) { $machines.withLock { $0.append(machine) } }
        if !state.computers.contains(where: { $0.id == machine.id }) { state.computers.append(Computer(machine)) }
        return watch(state)

      case let .machineTrusted(id, fingerprint):
        guard let index = state.computers.firstIndex(where: { $0.id == id }),
          state.computers[index].reach == .newServer, state.computers[index].detail == fingerprint
        else { return .none }
        @Shared(.ownMachines) var machines
        $machines.withLock { all in all.indices.filter { all[$0].id == id }.forEach { all[$0].trusted = fingerprint } }
        return again(&state, id)

      case let .machineRemoved(id):
        @Shared(.ownMachines) var machines
        $machines.withLock { $0.removeAll { $0.id == id } }
        @Shared(.givenKeys) var givenKeys
        $givenKeys.withLock { $0[id] = nil }
        state.computers.removeAll { $0.id == id && $0.server.isOwnMachine }
        forgetComputersTakenAway(state)
        return watch(state)

      case let .askAgainTapped(id):
        return again(&state, id)

      case let .serversRead(servers):
        return takeIn(&state, servers) ? watch(state) : .none

      case let .letIn(id, listing):
        guard let index = state.computers.firstIndex(where: { $0.id == id }) else { return .none }
        if case let .failure(error) = listing, Reach(atTheDoor: error) == .keyNotThere { return notLetIn(&state, index, .notLetIn) }
        state.computers[index].hear(listing)
        remember(state.computers[index])
        let opens = found(&state, state.computers[index])
        return .merge(opens, watch(state))

      case let .letInFailed(id, reach):
        guard let index = state.computers.firstIndex(where: { $0.id == id }) else { return .none }
        return notLetIn(&state, index, reach)
      }
    }
  }

  /// The page is open: the account says which servers it bought. A phone signed out of it knows none.
  private func entered(_ state: inout State) -> Effect<Action> {
    @Shared(.rhobearAccount) var account
    guard let account else {
      _ = takeIn(&state, [])
      return watch(state)
    }
    let reads = Effect<Action>.run { [cloud] send in
      // What is known stays when the cloud can't be asked.
      if let servers = try? await cloud.servers(account) { await send(.serversRead(servers)) }
    }
    return .merge(watch(state), reads.cancellable(id: CancelID.servers, cancelInFlight: true))
  }

  /// Whether anything changed.
  private func takeIn(_ state: inout State, _ servers: [RhobearServer]) -> Bool {
    @Shared(.ownMachines) var machines
    let before = Dictionary(machines.map { ($0.id, $0) }) { first, _ in first }
    var bought: [OwnMachine] = []
    for var machine in servers.compactMap({ OwnMachine($0) }) where !bought.contains(where: { $0.id == machine.id }) {
      machine.trusted = before[machine.id]?.trusted
      bought.append(machine)
    }
    let now = machines.filter { own in own.boughtID == nil && !bought.contains { $0.id == own.id } } + bought
    guard now != machines else { return false }
    $machines.withLock { $0 = now }
    state.computers = state.computers.compactMap { computer in
      guard computer.server.isOwnMachine else { return computer }
      guard let machine = now.first(where: { $0.id == computer.id }) else { return nil }
      return machine == before[machine.id] ? computer : Computer(machine)
    }
    for machine in now where !state.computers.contains(where: { $0.id == machine.id }) { state.computers.append(Computer(machine)) }
    forgetComputersTakenAway(state)
    return true
  }

  /// Few and further apart: a server shuts out whoever keeps failing at its door.
  private nonisolated static let letInWaits: [Duration] = [.seconds(1), .seconds(4), .seconds(10), .seconds(20), .seconds(30)]

  /// A bought server that doesn’t know this iPhone’s key gets it from the account, with nothing for the person to do.
  private func letIn(_ state: inout State, _ index: Int, _ error: OpenCodeClientError) -> Effect<Action>? {
    @Shared(.rhobearAccount) var account
    let computer = state.computers[index]
    guard computer.isBought, let account else { return nil }
    state.computers[index].reach = .lettingIn
    state.computers[index].terminals = []
    return .run { [cloud, client, clock] send in
      let shut: Reach?
      do throws(RhobearAccountError) {
        shut = switch try await cloud.letIn(account, publicKey: error.message)[computer.boughtID ?? ""] {
        case "offline", "failed": .notLetIn
        case "not_supported": .serverTooOld
        default: nil
        }
      } catch {
        shut = error.code == "too_many_ssh_keys" ? .tooManyKeys : .notLetIn
      }
      if let shut { return await send(.letInFailed(computerID: computer.id, shut)) }
      var listing: Result<TerminalList, OpenCodeClientError> = .failure(error)
      for wait in Self.letInWaits {
        try await clock.sleep(for: wait)
        listing = await Self.ask(client, computer.server)
        guard case let .failure(error) = listing, Reach(atTheDoor: error) == .keyNotThere else { break }
      }
      await send(.letIn(computerID: computer.id, listing))
    }
    .cancellable(id: CancelID.letIn(computer.id), cancelInFlight: true)
  }

  private func notLetIn(_ state: inout State, _ index: Int, _ reach: Reach) -> Effect<Action> {
    state.computers[index].reach = reach
    return found(&state, state.computers[index])
  }

  private static func ask(_ client: TerminalsClient, _ server: OpenCodeServer) async -> Result<TerminalList, OpenCodeClientError> {
    do throws(OpenCodeClientError) { return .success(try await client.list(server)) } catch { return .failure(error) }
  }

  private func again(_ state: inout State, _ id: String) -> Effect<Action> {
    guard let index = state.computers.firstIndex(where: { $0.id == id }) else { return .none }
    state.computers[index].reach = .waiting
    state.computers[index].detail = nil
    return watch(state)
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
    return state.lock == .open ? entered(&state) : ask(&state)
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
    return .merge(state.computers.filter { !$0.reach.waitsForPerson }.map { computer in
      .run { [client, clock] send in
        while !Task.isCancelled {
          let listing = await Self.ask(client, computer.server)
          await send(.listed(computerID: computer.id, listing))
          if case let .failure(error) = listing, Reach(atTheDoor: error) != nil { return }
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
