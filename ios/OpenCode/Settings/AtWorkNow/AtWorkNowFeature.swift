import ComposableArchitecture
import Foundation

/// Settings › At Work Now: every saved computer, how it is doing, and the
/// chats its agents are running right now. Each computer is asked on its own,
/// every five seconds while the page is up, and nothing here changes which
/// computer the app uses.
@Reducer
struct AtWorkNowFeature {
  @ObservableState
  struct State: Equatable {
    /// The computer in use, first in `computers`.
    var current: OpenCodeServer?
    var computers: [Computer]
    /// Nothing has answered yet: the page shows the app's loading look.
    var isLoading: Bool
    var isOnScreen = false
    var isSceneActive = true
    var isLoopRunning = false
    /// A chat the person tapped, for the view to open and then clear.
    var openRequest: OpenRequest?

    init(current: OpenCodeServer?, saved: [OpenCodeServer] = []) {
      let all = Self.ordered(current: current, saved: saved).map {
        Computer(server: $0, isCurrent: $0.persistenceID == current?.persistenceID)
      }
      self.current = current
      computers = all
      isLoading = !all.isEmpty
    }

    /// The computer in use first, then the others by the name a person sees.
    static func ordered(current: OpenCodeServer?, saved: [OpenCodeServer]) -> [OpenCodeServer] {
      var others = saved
      if let current {
        others.removeAll { $0.persistenceID == current.persistenceID }
      }
      others.sort { $0.friendlyName.localizedStandardCompare($1.friendlyName) == .orderedAscending }
      return current.map { [$0] + others } ?? others
    }

    var isWatching: Bool { isOnScreen && isSceneActive }
  }

  struct Computer: Equatable, Identifiable, Sendable {
    var server: OpenCodeServer
    var isCurrent: Bool
    var reach: Reach = .waiting
    var health: OpenCodeServerHealth?
    /// What was read of each chat: kept, so a title is read once.
    var sessions: [String: SessionRead] = [:]
    var activeIDs: Set<String> = []
    var chats: [Chat] = []
    var lastSeen: Date?
    var lastAskedAt: Date?
    var lastAskFailed = false
    var isAsking = false
    /// Chats whose read is on its way: each is read once.
    var reading: Set<String> = []

    var id: String { server.persistenceID }
    var name: String { server.friendlyName }
  }

  /// What a computer is doing, in words.
  enum Reach: Equatable, Sendable {
    /// The first ask of this visit hasn't come back.
    case waiting
    case atWork
    case quiet
    case off
    case signInFailed

    var words: String {
      switch self {
      case .waiting: "Checking…"
      case .atWork: "At Work"
      case .quiet: "Quiet"
      case .off: "Off or not reachable"
      case .signInFailed: "Sign-in failed"
      }
    }
  }

  struct SessionRead: Equatable, Sendable {
    var title: String?
    var directory: String?
    var parentID: String?

    init(session: OpenCodeSession) {
      title = session.title.isEmpty ? nil : session.title
      directory = session.directory.isEmpty ? nil : session.directory
      parentID = session.parentID
    }

    var folderName: String? {
      directory?.split(separator: "/").last.map(String.init)
    }
  }

  /// One top chat at work, and how many of its helpers run under it.
  struct Chat: Equatable, Identifiable, Sendable {
    var id: String
    var title: String?
    var folder: String?
    var helpers: Int
  }

  struct OpenRequest: Equatable, Sendable {
    var server: OpenCodeServer
    var sessionID: String
  }

  enum AskResult: Equatable, Sendable {
    case answered(OpenCodeAtWorkInfo, Set<String>)
    case failed(OpenCodeClientError)
  }

  @CasePathable
  enum Action: Equatable {
    case task
    case disappeared
    case sceneChanged(Bool)
    case tick
    case askAgain(String)
    case asked(serverID: String, AskResult)
    case sessionRead(serverID: String, sessionID: String, Result<SessionRead, OpenCodeClientError>)
    case chatTapped(serverID: String, sessionID: String)
    case openHandled
  }

  nonisolated enum CancelID: Hashable, Sendable {
    case loop
    case ask(String)
    case askAgain(String)
    case read(String, String)
  }

  /// How often every computer is asked while the page is up.
  static let pollInterval: Duration = .seconds(5)
  /// A health answer without `cpu.busy` is asked again after this.
  static let busyRetryDelay: Duration = .seconds(2)
  /// How far a helper's chain is followed to find its top chat.
  static let maxParentHops = 8

  @Dependency(\.openCodeClient) var openCodeClient
  @Dependency(\.continuousClock) var clock
  @Dependency(\.date) var date

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        state.isOnScreen = true
        return start(&state)

      case .disappeared:
        state.isOnScreen = false
        return stop(&state)

      case let .sceneChanged(active):
        state.isSceneActive = active
        return state.isWatching ? start(&state) : stop(&state)

      case .tick:
        guard state.isWatching else { return .none }
        return askAll(&state)

      case let .askAgain(serverID):
        guard state.isWatching,
              let index = state.computers.firstIndex(where: { $0.id == serverID }),
              !state.computers[index].isAsking
        else { return .none }
        return ask(index, &state)

      case let .asked(serverID, result):
        guard let index = state.computers.firstIndex(where: { $0.id == serverID }),
              state.computers[index].isAsking
        else { return .none }
        state.computers[index].isAsking = false
        state.computers[index].lastAskedAt = date.now
        state.isLoading = false
        switch result {
        case let .answered(info, activeIDs):
          state.computers[index].server = info.server
          state.computers[index].health = info.health
          state.computers[index].activeIDs = activeIDs
          state.computers[index].reach = activeIDs.isEmpty ? .quiet : .atWork
          state.computers[index].lastSeen = date.now
          state.computers[index].lastAskFailed = false
          rebuildChats(&state, index)
          return .merge(readMissing(&state, index), askAgainIfBusyIsMissing(&state, index))
        case let .failed(error):
          state.computers[index].lastAskFailed = true
          state.computers[index].reach = error.statusCode == 401 ? .signInFailed : .off
          return .none
        }

      case let .sessionRead(serverID, sessionID, result):
        guard let index = state.computers.firstIndex(where: { $0.id == serverID }) else { return .none }
        state.computers[index].reading.remove(sessionID)
        // A chat that can't be read waits for the next five-second ask:
        // asking again from here would never stop.
        guard case let .success(read) = result else { return .none }
        state.computers[index].sessions[sessionID] = read
        rebuildChats(&state, index)
        guard state.isWatching else { return .none }
        return readMissing(&state, index)

      case let .chatTapped(serverID, sessionID):
        guard let computer = state.computers.first(where: { $0.id == serverID }) else { return .none }
        state.openRequest = OpenRequest(server: computer.server, sessionID: sessionID)
        return .none

      case .openHandled:
        state.openRequest = nil
        return .none
      }
    }
  }

  private func start(_ state: inout State) -> Effect<Action> {
    guard state.isWatching else { return .none }
    let asks = askAll(&state)
    guard !state.isLoopRunning else { return asks }
    state.isLoopRunning = true
    return .merge([asks, loop()])
  }

  private func loop() -> Effect<Action> {
    .run { [clock] send in
      while !Task.isCancelled {
        do { try await clock.sleep(for: Self.pollInterval) } catch { return }
        guard !Task.isCancelled else { return }
        await send(.tick)
      }
    }
    .cancellable(id: CancelID.loop)
  }

  private func stop(_ state: inout State) -> Effect<Action> {
    state.isLoopRunning = false
    var effects: [Effect<Action>] = [.cancel(id: CancelID.loop)]
    for index in state.computers.indices {
      let id = state.computers[index].id
      state.computers[index].isAsking = false
      for sessionID in state.computers[index].reading {
        effects.append(.cancel(id: CancelID.read(id, sessionID)))
      }
      state.computers[index].reading = []
      effects.append(.cancel(id: CancelID.ask(id)))
      effects.append(.cancel(id: CancelID.askAgain(id)))
    }
    return .merge(effects)
  }

  private func askAll(_ state: inout State) -> Effect<Action> {
    var effects: [Effect<Action>] = []
    for index in state.computers.indices where !state.computers[index].isAsking {
      effects.append(ask(index, &state))
    }
    return .merge(effects)
  }

  private func ask(_ index: Int, _ state: inout State) -> Effect<Action> {
    let server = state.computers[index].server
    let id = state.computers[index].id
    state.computers[index].isAsking = true
    return .run { [openCodeClient] send in
      do throws(OpenCodeClientError) {
        let info = try await openCodeClient.atWorkInfo(server)
        let active = try await openCodeClient.activeSessionIDs(info.server)
        guard !Task.isCancelled else { return }
        await send(.asked(serverID: id, .answered(info, active)))
      } catch {
        guard !Task.isCancelled else { return }
        await send(.asked(serverID: id, .failed(error)))
      }
    }
    .cancellable(id: CancelID.ask(id), cancelInFlight: true)
  }

  /// A health answer without `cpu.busy` comes from a computer still warming
  /// up: ask this one again shortly, and show no percent until it answers.
  private func askAgainIfBusyIsMissing(_ state: inout State, _ index: Int) -> Effect<Action> {
    let computer = state.computers[index]
    let id = computer.id
    guard let health = computer.health, let cpu = health.cpu, cpu.busy == nil else {
      return .cancel(id: CancelID.askAgain(id))
    }
    return .run { [clock] send in
      do { try await clock.sleep(for: Self.busyRetryDelay) } catch { return }
      guard !Task.isCancelled else { return }
      await send(.askAgain(id))
    }
    .cancellable(id: CancelID.askAgain(id), cancelInFlight: true)
  }

  /// Reads every chat the page hasn't read yet: the active ones, and each
  /// parent above them that its top chat's title needs.
  private func readMissing(_ state: inout State, _ index: Int) -> Effect<Action> {
    let computer = state.computers[index]
    var needed: [String] = []
    var seen: Set<String> = []
    for id in computer.activeIDs.sorted() {
      var current = id
      var hops = 0
      while hops < Self.maxParentHops {
        guard let read = computer.sessions[current] else {
          if seen.insert(current).inserted { needed.append(current) }
          break
        }
        guard let parent = read.parentID else { break }
        guard computer.sessions[parent] != nil else {
          if seen.insert(parent).inserted { needed.append(parent) }
          break
        }
        current = parent
        hops += 1
      }
    }
    needed.removeAll { computer.reading.contains($0) }
    guard !needed.isEmpty else { return .none }
    state.computers[index].reading.formUnion(needed)
    let server = computer.server
    let serverID = computer.id
    return .merge(needed.map { sessionID in
      .run { [openCodeClient] send in
        do throws(OpenCodeClientError) {
          let session = try await openCodeClient.atWorkSession(server, sessionID)
          guard !Task.isCancelled else { return }
          await send(.sessionRead(serverID: serverID, sessionID: sessionID, .success(SessionRead(session: session))))
        } catch {
          guard !Task.isCancelled else { return }
          await send(.sessionRead(serverID: serverID, sessionID: sessionID, .failure(error)))
        }
      }
      .cancellable(id: CancelID.read(serverID, sessionID), cancelInFlight: true)
    })
  }

  private func rebuildChats(_ state: inout State, _ index: Int) {
    let computer = state.computers[index]
    var groups: [String: Chat] = [:]
    for id in computer.activeIDs {
      let top = topChat(of: id, sessions: computer.sessions)
      let read = computer.sessions[top]
      var chat = groups[top] ?? Chat(id: top, title: read?.title, folder: read?.folderName, helpers: 0)
      if id != top { chat.helpers += 1 }
      groups[top] = chat
    }
    state.computers[index].chats = groups.values.sorted { left, right in
      let order = (left.title ?? "").localizedStandardCompare(right.title ?? "")
      return order == .orderedSame ? left.id < right.id : order == .orderedAscending
    }
  }

  private func topChat(of id: String, sessions: [String: SessionRead]) -> String {
    var current = id
    var seen: Set<String> = [id]
    var hops = 0
    while hops < Self.maxParentHops,
          let parent = sessions[current]?.parentID,
          seen.insert(parent).inserted {
      current = parent
      hops += 1
    }
    return current
  }

  static func percentWords(_ busy: Double) -> String {
    "\(Int((min(1, max(0, busy)) * 100).rounded()))% busy"
  }

  static func spaceWords(_ space: OpenCodeServerHealth.Space?, memory: Bool = false) -> (text: String, isLow: Bool) {
    guard let space, let free = space.free else { return ("Not known", false) }
    let freeText = bytes(free, memory: memory)
    guard let total = space.total, total > 0 else { return ("\(freeText) free", false) }
    let isLow = Double(free) / Double(total) < 0.1
    return ("\(freeText) of \(bytes(total, memory: memory)) free", isLow)
  }

  static func freeFraction(_ space: OpenCodeServerHealth.Space?) -> Double? {
    guard let space, let free = space.free, let total = space.total, total > 0 else { return nil }
    return min(1, max(0, Double(free) / Double(total)))
  }

  /// Memory is sold in 1024s and disks in 1000s: a 64 GB computer says 64 GB.
  static func bytes(_ count: Int64, memory: Bool = false) -> String {
    ByteCountFormatter.string(fromByteCount: count, countStyle: memory ? .memory : .file)
  }

  /// A computer that answered without `health`: it predates the field.
  static func showsUpdateLine(_ computer: Computer) -> Bool {
    computer.health == nil && computer.reach != .waiting && !computer.lastAskFailed
  }

  /// "2 min ago", for the greyed line under what was last seen.
  static func relativeWords(since: Date, now: Date) -> String {
    let seconds = max(0, now.timeIntervalSince(since))
    if seconds < 60 { return "just now" }
    let minutes = Int(seconds / 60)
    if minutes < 60 { return "\(minutes) min ago" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours) h ago" }
    return "\(hours / 24) d ago"
  }
}
