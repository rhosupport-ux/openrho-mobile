import ComposableArchitecture
import Foundation

/// What the page asks of the connectors on this iPhone. Every change answers with the whole list as it is then.
nonisolated struct PhoneConnectorsClient: Sendable {
  typealias Answer = Result<[PhoneConnectorCard], PhoneConnectorProblem>

  var all: @Sendable () async -> [PhoneConnectorCard] = { [] }
  /// Address and, where the maker gave one, a key.
  var add: @Sendable (String, String) async -> Answer = { _, _ in .success([]) }
  var renew: @Sendable (String) async -> Answer = { _ in .success([]) }
  /// Connector, tool, on or off.
  var turn: @Sendable (String, String, Bool) async -> Answer = { _, _, _ in .success([]) }
  var remove: @Sendable (String) async -> Answer = { _ in .success([]) }
  /// Whether a model that can use tools is on this iPhone.
  var hasModel: @Sendable () async -> Bool = { true }

  /// Our own connector is signed in with the RHOBEAR account, so it leaves the iPhone with it.
  func forgetOurs() async {
    for card in await all() where card.isOurs { _ = await remove(card.id) }
  }
}

nonisolated extension PhoneConnectorsClient: DependencyKey {
  static let liveValue = Self(ThisPhone.connectors) {
    await ThisPhone.library.ready().contains(where: ThisPhone.usesTools)
  }
  static let testValue = Self()

  init(_ book: PhoneConnectorBook, hasModel: @escaping @Sendable () async -> Bool) {
    @Sendable func after(_ change: () async throws -> Void) async -> Answer {
      do { try await change() } catch { return .failure(PhoneConnectorProblem(error)) }
      return .success(await book.all())
    }
    self.init(
      all: { await book.all() },
      add: { address, key in await after { try await book.add(address, key: key) } },
      renew: { id in await after { try await book.renew(id) } },
      turn: { id, tool, on in await after { try await book.turn(tool, on: on, in: id) } },
      remove: { id in await after { try await book.remove(id) } },
      hasModel: hasModel
    )
  }
}

nonisolated extension DependencyValues {
  var phoneConnectors: PhoneConnectorsClient {
    get { self[PhoneConnectorsClient.self] }
    set { self[PhoneConnectorsClient.self] = newValue }
  }
}

/// Settings › Models on this iPhone › Connectors.
@Reducer
struct PhoneConnectorsFeature {
  @ObservableState
  struct State: Equatable {
    var cards: [PhoneConnectorCard] = []
    var hasModel = true
    var address = ""
    var key = ""
    var showsKey = false
    /// What is on its way: a connector’s id, or `adding`.
    var working: String?
    var problem: String?
    var confirmingRemove: PhoneConnectorCard?

    static let adding = "adding"
    var hasOurs: Bool { cards.contains(where: \.isOurs) }
    var on: Int { cards.reduce(0) { $0 + $1.on.count } }
    var canAdd: Bool { working == nil && !address.trimmingCharacters(in: .whitespaces).isEmpty }
  }

  enum Action: Equatable {
    case task
    case read([PhoneConnectorCard], hasModel: Bool)
    case addressChanged(String)
    case keyChanged(String)
    case keyShown
    case addTapped
    case oursTapped
    case toolTapped(id: String, tool: String, on: Bool)
    case renewTapped(String)
    case removeTapped(String)
    case removeConfirmed
    case removeCancelled
    case changed(PhoneConnectorsClient.Answer)
    case disappeared
  }

  nonisolated private enum CancelID: Hashable, Sendable { case change }

  @Dependency(\.phoneConnectors) var client

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        return .run { [client] send in
          await send(.read(await client.all(), hasModel: await client.hasModel()))
        }

      case let .read(cards, hasModel):
        state.cards = cards
        state.hasModel = hasModel
        return .none

      case let .addressChanged(address):
        state.address = address
        return .none

      case let .keyChanged(key):
        state.key = key
        return .none

      case .keyShown:
        state.showsKey = true
        return .none

      case .addTapped:
        guard state.canAdd else { return .none }
        return add(state.address, key: state.showsKey ? state.key.trimmingCharacters(in: .whitespacesAndNewlines) : "", &state)

      case .oursTapped:
        guard state.working == nil, !state.hasOurs else { return .none }
        return add(PhoneConnectorCard.ours.absoluteString, key: "", &state)

      case let .toolTapped(id, tool, on):
        guard state.working == nil else { return .none }
        return change(id, &state) { [client] in await client.turn(id, tool, on) }

      case let .renewTapped(id):
        guard state.working == nil else { return .none }
        return change(id, &state) { [client] in await client.renew(id) }

      case let .removeTapped(id):
        state.confirmingRemove = state.cards.first { $0.id == id }
        return .none

      case .removeCancelled:
        state.confirmingRemove = nil
        return .none

      case .removeConfirmed:
        guard let id = state.confirmingRemove?.id, state.working == nil else { return .none }
        state.confirmingRemove = nil
        return change(id, &state) { [client] in await client.remove(id) }

      case let .changed(answer):
        let added = state.working == State.adding
        state.working = nil
        switch answer {
        case let .success(cards):
          state.cards = cards
          if added {
            state.address = ""
            state.key = ""
            state.showsKey = false
          }
        case let .failure(problem):
          state.problem = problem.words
        }
        return .none

      case .disappeared:
        // Leaving the page closes a sign-in that is still open; a pasted key doesn’t stay behind.
        state.working = nil
        state.key = ""
        return .cancel(id: CancelID.change)
      }
    }
  }

  private func add(_ address: String, key: String, _ state: inout State) -> Effect<Action> {
    change(State.adding, &state) { [client] in await client.add(address, key) }
  }

  private func change(
    _ what: String, _ state: inout State, _ work: @escaping @Sendable () async -> PhoneConnectorsClient.Answer
  ) -> Effect<Action> {
    state.working = what
    state.problem = nil
    return .run { send in await send(.changed(await work())) }
      .cancellable(id: CancelID.change)
  }
}
