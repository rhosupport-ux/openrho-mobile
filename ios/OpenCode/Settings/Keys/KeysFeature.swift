import ComposableArchitecture
import Foundation

/// Settings › Keys: which makers this computer holds a key for (what the
/// computer lists, never the key), **Add a Key** (choose the maker, paste,
/// save) and a pick between several saved keys. From away the key door lets
/// this phone in once; at home the ordinary calls are used.
@Reducer
struct KeysFeature {
  /// One saved key: its label, never the key itself.
  nonisolated struct SavedKey: Equatable, Identifiable, Sendable {
    var id: String
    var label: String
    var credentialID: String?

    var title: String {
      let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty || trimmed.lowercased() == "default" ? "Default" : trimmed
    }

    var canPick: Bool { credentialID != nil }
  }

  /// A model maker the computer lists, and the keys it holds for it.
  nonisolated struct Maker: Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// Whether a key can be added here: the computer offers a key method, or
    /// the key door takes one for it from away.
    var offersKey: Bool
    /// The key in use, when one of `keys` is.
    var activeID: String?
    var keys: [SavedKey]
  }

  /// Why the page can't list keys, each with its own next step.
  enum PageProblem: Equatable, Sendable {
    /// The computer didn't answer.
    case unreachable(String)
    /// OpenRho on the computer predates the route.
    case tooOld
    case other(String)
  }

  /// The Add a Key sheet, one step at a time.
  enum AddKey: Equatable, Identifiable, Sendable {
    case choosing
    case key(Maker)
    case saving(Maker)
    case done(Maker)
    case refused(Maker, String)

    var id: String { "add" }
  }

  @ObservableState
  struct State: Equatable {
    var server: OpenCodeServer
    /// Nil until the computer's list arrives.
    var makers: [Maker]?
    var isLoading = false
    var error: PageProblem?
    /// From away, the computer doesn't know this phone yet.
    var needsDoor = false
    var sheet: AddKey?
    var pickingID: String?
    var pickError: String?
    /// Counts saved keys: the view tells Settings, which asks the chats again.
    var saved = 0
    @Presents var door: KeyDoorFeature.State?

    init(server: OpenCodeServer) {
      self.server = server
    }

    /// Through the relay: the door is the only way to add or pick.
    var isAway: Bool { !server.relayPath.isEmpty }

    var keyMakers: [Maker] { makers?.filter { !$0.keys.isEmpty } ?? [] }

    var addableMakers: [Maker] { makers?.filter { $0.offersKey } ?? [] }

    func maker(_ id: String) -> Maker? { makers?.first { $0.id == id } }
  }

  enum Action: Equatable, Sendable {
    case task
    case loaded([OpenCodeIntegration])
    case loadFailed(OpenCodeClientError)
    case doorTapped
    case addKeyTapped
    case makerPicked(String)
    /// The key itself, once: it is never put in `State`.
    case keySubmitted(String)
    case keySaved(String)
    case keyRefused(makerID: String, message: String, needsDoor: Bool)
    case sheetClosed
    case keyPicked(makerID: String, keyID: String)
    case keyPickedDone(makerID: String, keyID: String)
    case keyPickFailed(message: String, needsDoor: Bool)
    case door(PresentationAction<KeyDoorFeature.Action>)
  }

  nonisolated private enum CancelID {
    case load, submit, pick
  }

  private static let claudePlan = "claude-agent"

  /// One door for the page's life: it holds the meeting behind the six digits
  /// between two actions, and `body` is built anew for each.
  private let keyDoorFeature = KeyDoorFeature()

  @Dependency(\.openCodeClient) var openCodeClient
  @Dependency(\.keyDoor) var keyDoor
  @Dependency(\.haptics) var haptics

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        return load(&state)

      case let .loaded(integrations):
        return loaded(&state, integrations)

      case let .loadFailed(error):
        return loadFailed(&state, error)

      case .doorTapped:
        guard state.needsDoor, state.door == nil, state.sheet == nil else { return .none }
        state.door = KeyDoorFeature.State(server: state.server)
        return .run { _ in await haptics.play(.tap) }

      case .addKeyTapped:
        guard state.sheet == nil, state.door == nil, !state.needsDoor, state.makers != nil else { return .none }
        let makers = state.addableMakers
        guard let first = makers.first else { return .none }
        state.sheet = makers.count == 1 ? .key(first) : .choosing
        return .run { _ in await haptics.play(.tap) }

      case let .makerPicked(id):
        guard let sheet = state.sheet, case .choosing = sheet, let maker = state.maker(id) else { return .none }
        state.sheet = .key(maker)
        return .none

      case let .keySubmitted(key):
        return submit(&state, key)

      case let .keySaved(id):
        return keySaved(&state, id)

      case let .keyRefused(id, message, needsDoor):
        return keyRefused(&state, id, message, needsDoor: needsDoor)

      case .sheetClosed:
        state.sheet = nil
        return .none

      case let .keyPicked(makerID, keyID):
        return pick(&state, makerID, keyID)

      case let .keyPickedDone(makerID, keyID):
        return keyPickedDone(&state, makerID, keyID)

      case let .keyPickFailed(message, needsDoor):
        return keyPickFailed(&state, message, needsDoor: needsDoor)

      case .door(.presented(.finished)):
        let server = state.server
        state.door = nil
        return .merge(.cancel(id: KeyDoorFeature.CancelID(server)), load(&state))

      case .door(.presented(.closed)):
        let server = state.server
        let wasIn = state.door?.isIn == true
        state.door = nil
        let cancel = Effect<Action>.cancel(id: KeyDoorFeature.CancelID(server))
        return wasIn ? .merge(cancel, load(&state)) : cancel

      case .door:
        return .none
      }
    }
    .ifLet(\.$door, action: \.door) {
      keyDoorFeature
    }
  }

  // Reading

  private func load(_ state: inout State) -> Effect<Action> {
    state.isLoading = true
    state.error = nil
    state.needsDoor = false
    let server = state.server
    return .run { [openCodeClient] send in
      do throws(OpenCodeClientError) {
        await send(.loaded(try await openCodeClient.integrations(server)))
      } catch {
        await send(.loadFailed(error))
      }
    }
    .cancellable(id: CancelID.load, cancelInFlight: true)
  }

  private func loaded(_ state: inout State, _ integrations: [OpenCodeIntegration]) -> Effect<Action> {
    state.isLoading = false
    state.error = nil
    state.needsDoor = false
    state.pickError = nil
    state.makers = Self.makers(from: integrations, away: state.isAway, previous: state.makers)
    return .none
  }

  private func loadFailed(_ state: inout State, _ error: OpenCodeClientError) -> Effect<Action> {
    state.isLoading = false
    if error.isPhoneNotLetIn {
      state.needsDoor = true
      state.makers = nil
      state.error = nil
      return .none
    }
    if error.statusCode == 404 || error.isUnsupported || error.refusal == "machine_scope" {
      state.error = .tooOld
      return .none
    }
    if error.statusCode == nil || error.transport != nil {
      state.error = .unreachable(state.server.friendlyName)
      return .none
    }
    state.error = .other(error.message)
    return .none
  }

  // Adding

  private func submit(_ state: inout State, _ key: String) -> Effect<Action> {
    let maker: Maker
    switch state.sheet {
    case let .key(chosen), let .refused(chosen, _): maker = chosen
    case .choosing, .saving, .done, nil: return .none
    }
    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return .none }
    state.sheet = .saving(maker)
    let server = state.server
    let isAway = state.isAway
    let provider = KeyDoor.Provider(rawValue: maker.id)
    return .merge(
      .run { _ in await haptics.play(.tap) },
      .run { [keyDoor, openCodeClient] send in
        if isAway {
          guard let provider else {
            await send(.keyRefused(makerID: maker.id, message: KeyDoorWords.unknownPhone(server.friendlyName), needsDoor: false))
            return
          }
          do throws(KeyDoorError) {
            try await keyDoor.send(server, .add(provider, key: trimmed))
            await send(.keySaved(maker.id))
          } catch {
            await send(.keyRefused(makerID: maker.id, message: Self.doorWords(error, server), needsDoor: Self.needsDoor(error)))
          }
        } else {
          do throws(OpenCodeClientError) {
            try await openCodeClient.connectIntegrationKey(server, maker.id, trimmed)
            await send(.keySaved(maker.id))
          } catch {
            await send(.keyRefused(makerID: maker.id, message: Self.keyWords(error, server), needsDoor: false))
          }
        }
      }
      .cancellable(id: CancelID.submit, cancelInFlight: true)
    )
  }

  private func keySaved(_ state: inout State, _ makerID: String) -> Effect<Action> {
    // The sheet may have been swiped away while the computer saved it: the
    // key is saved all the same, so the list and the chats hear of it.
    if let sheet = state.sheet, case let .saving(maker) = sheet, maker.id == makerID {
      state.sheet = .done(maker)
    }
    state.saved += 1
    return .merge(
      .run { _ in await haptics.play(.success) },
      load(&state)
    )
  }

  private func keyRefused(
    _ state: inout State, _ makerID: String, _ message: String, needsDoor: Bool
  ) -> Effect<Action> {
    guard let sheet = state.sheet, case let .saving(maker) = sheet, maker.id == makerID else { return .none }
    if needsDoor {
      state.sheet = nil
      state.needsDoor = true
      state.makers = nil
      state.error = nil
    } else {
      state.sheet = .refused(maker, message)
    }
    return .run { _ in await haptics.play(.error) }
  }

  // Picking

  private func pick(_ state: inout State, _ makerID: String, _ keyID: String) -> Effect<Action> {
    guard state.pickingID == nil,
      let maker = state.maker(makerID),
      let key = maker.keys.first(where: { $0.id == keyID }),
      let credentialID = key.credentialID,
      maker.activeID != keyID
    else { return .none }
    let server = state.server
    let isAway = state.isAway
    let provider = KeyDoor.Provider(rawValue: maker.id)
    if isAway, provider == nil { return .none }
    state.pickingID = keyID
    state.pickError = nil
    return .merge(
      .run { _ in await haptics.play(.selection) },
      .run { [keyDoor, openCodeClient] send in
        if isAway, let provider {
          do throws(KeyDoorError) {
            try await keyDoor.send(server, .pick(provider, credentialID: credentialID))
            await send(.keyPickedDone(makerID: makerID, keyID: keyID))
          } catch {
            await send(.keyPickFailed(message: Self.doorWords(error, server), needsDoor: Self.needsDoor(error)))
          }
        } else {
          do throws(OpenCodeClientError) {
            try await openCodeClient.activateIntegrationCredential(server, credentialID)
            await send(.keyPickedDone(makerID: makerID, keyID: keyID))
          } catch {
            await send(.keyPickFailed(message: Self.keyWords(error, server), needsDoor: false))
          }
        }
      }
      .cancellable(id: CancelID.pick, cancelInFlight: true)
    )
  }

  private func keyPickedDone(_ state: inout State, _ makerID: String, _ keyID: String) -> Effect<Action> {
    state.pickingID = nil
    if var makers = state.makers, let index = makers.firstIndex(where: { $0.id == makerID }),
      makers[index].keys.contains(where: { $0.id == keyID })
    {
      makers[index].activeID = keyID
      state.makers = makers
    }
    return .merge(
      .run { _ in await haptics.play(.success) },
      load(&state)
    )
  }

  private func keyPickFailed(_ state: inout State, _ message: String, needsDoor: Bool) -> Effect<Action> {
    state.pickingID = nil
    if needsDoor {
      state.needsDoor = true
      state.makers = nil
      state.pickError = nil
    } else {
      state.pickError = message
    }
    return .run { _ in await haptics.play(.error) }
  }

  // The computer's list, as this page shows it

  static func makers(
    from integrations: [OpenCodeIntegration], away: Bool, previous: [Maker]?
  ) -> [Maker] {
    integrations.map { integration in
      let keys = integration.accounts
        .filter { $0.method == .key || $0.method == .environment }
        .map { account in
          SavedKey(
            id: account.credentialID ?? account.id,
            label: account.method == .environment ? "From \(account.label)" : account.label,
            credentialID: account.credentialID
          )
        }
      // From away the computer names no ways to connect: the door's own
      // providers are the only keys it takes. The Claude plan's sign-in is
      // never offered on a phone.
      let offersKey = integration.id == Self.claudePlan
        ? false
        : (away ? KeyDoor.Provider(rawValue: integration.id) != nil : integration.offersKey)
      let previousActive = previous?.first { $0.id == integration.id }?.activeID
      let active: String?
      if let activeID = integration.activeCredentialID {
        active = keys.contains { $0.id == activeID } ? activeID : nil
      } else {
        active = previousActive.flatMap { id in keys.contains { $0.id == id } ? id : nil } ?? keys.first?.id
      }
      return Maker(id: integration.id, name: integration.name, offersKey: offersKey, activeID: active, keys: keys)
    }
  }

  static func needsDoor(_ error: KeyDoorError) -> Bool {
    switch error {
    case .closed, .notLetIn, .notThatComputer:
      true
    case let .request(request):
      request.isPhoneNotLetIn
    default:
      false
    }
  }

  /// What a refusal of the door says on this page.
  static func doorWords(_ error: KeyDoorError, _ server: OpenCodeServer) -> String {
    let name = server.friendlyName
    switch error {
    case .unsupported:
      return KeyDoorWords.unsupported(name)
    case .closed, .notThatComputer, .notLetIn:
      return KeyDoorWords.unknownPhone(name)
    case .keyGone:
      return KeyDoorWords.keyGone(name)
    case .keyFormat:
      return KeyDoorWords.keyFormat
    case .keyRefused:
      return KeyDoorWords.keyRefused(name)
    case let .request(request):
      if request.statusCode == 404 || request.isUnsupported { return KeyDoorWords.unsupported(name) }
      if request.statusCode == nil || request.transport != nil { return KeyDoorWords.unreachable(name) }
      return request.message
    }
  }

  /// What the ordinary call's refusal says on this page.
  static func keyWords(_ error: OpenCodeClientError, _ server: OpenCodeServer) -> String {
    let name = server.friendlyName
    switch error.refusal ?? "" {
    case "key_format": return KeyDoorWords.keyFormat
    case "key_refused", "provider_unknown": return KeyDoorWords.keyRefused(name)
    case "key_gone": return KeyDoorWords.keyGone(name)
    case "machine_scope": return KeyDoorWords.unsupported(name)
    default: break
    }
    if error.statusCode == 404 || error.isUnsupported { return KeyDoorWords.unsupported(name) }
    if error.statusCode == nil || error.transport != nil { return KeyDoorWords.unreachable(name) }
    return error.message
  }
}