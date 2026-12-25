import ComposableArchitecture
import Foundation
import PhoneMail

/// What the page asks of the mail on this iPhone.
nonisolated struct PhoneMailClient: Sendable {
  /// The mailboxes and mails now, and again after each change.
  var states: @Sendable () async -> AsyncStream<PhoneMail> = { .finished }
  var hasModel: @Sendable () async -> Bool = { true }
  /// Address, password, server, port. The reason when it didn’t work.
  var add: @Sendable (String, String, String, Int) async -> String? = { _, _, _, _ in nil }
  var remove: @Sendable (String) async -> Void = { _ in }
  var check: @Sendable () async -> Void = {}
  var sort: @Sendable () async -> Void = {}
  var checkByItself: @Sendable (Bool) async -> Void = { _ in }
  /// Whether iOS lets the app show notices; asks once when it was never asked.
  var mayNotify: @Sendable (_ asks: Bool) async -> Bool = { _ in true }
}

nonisolated extension PhoneMailClient: DependencyKey {
  static let liveValue = Self(
    states: { await ThisPhone.mail.states() },
    hasModel: { await !ThisPhone.library.chatModels().isEmpty },
    add: { address, password, host, port in
      do {
        try await ThisPhone.mail.add(address, password: password, host: host, port: port)
        return nil
      } catch { return (error as? PhoneMailProblem)?.words ?? "That didn’t work. Try again." }
    },
    remove: { id in
      try? await ThisPhone.mail.remove(id)
      await PhoneMailSchedule.keep()
    },
    check: {
      // A full iPhone can’t keep what came in. The next look fetches it again.
      guard (try? await ThisPhone.checkMail(seen: true)) != nil else { return }
      await PhoneMailSchedule.sortedOnScreen()
    },
    sort: {
      guard (try? await ThisPhone.sortMail()) != nil else { return }
      await PhoneMailSchedule.sortedOnScreen()
    },
    checkByItself: { on in
      try? await ThisPhone.mail.checkByItself(on)
      await PhoneMailSchedule.keep()
    },
    mayNotify: { asks in
      let permission = NotificationPermissionClient.liveValue
      let now = await permission.status()
      return (asks && now == .notDetermined ? await permission.request() : now) != .disabled
    }
  )
  static let testValue = Self()
}

nonisolated extension DependencyValues {
  var phoneMail: PhoneMailClient {
    get { self[PhoneMailClient.self] }
    set { self[PhoneMailClient.self] = newValue }
  }
}

/// Settings › Models on this iPhone › Mail (Android PhoneMailFeature).
@Reducer
struct PhoneMailFeature {
  nonisolated enum Work: Equatable, Sendable { case adding, checking }

  @ObservableState
  struct State: Equatable {
    var mail = PhoneMail()
    var hasModel = true
    var mayNotify = true
    var address = ""
    var password = ""
    var host = ""
    var port = "\(MailMaker.port)"
    var working: Work?
    var problem: String?
    var showsRest = false
    var confirmingRemove: PhoneMailbox?

    private var typed: String { address.trimmingCharacters(in: .whitespaces) }
    private var typedHost: String { host.trimmingCharacters(in: .whitespaces) }
    private var portNumber: Int? { Int(port.trimmingCharacters(in: .whitespaces)).flatMap { (1...65_535).contains($0) ? $0 : nil } }
    var isAddress: Bool { MailMaker.isAddress(typed) }
    /// The company behind the address, once it is a whole address.
    var maker: MailMaker? { isAddress ? MailMaker.of(typed) : nil }
    var asksServer: Bool { isAddress && maker == nil }
    var takesPassword: Bool { maker?.takesPassword != false }
    var canAdd: Bool {
      working == nil && isAddress && takesPassword && !password.trimmingCharacters(in: .whitespaces).isEmpty
        && (maker != nil || (!typedHost.isEmpty && !typedHost.contains { $0.isWhitespace || $0 == "/" } && portNumber != nil))
    }
    var server: (host: String, port: Int) { maker.map { ($0.host, MailMaker.port) } ?? (typedHost, portNumber ?? MailMaker.port) }

    var matter: [PhoneMailItem] { mail.items.filter { $0.matters == true } }
    var unsorted: [PhoneMailItem] { mail.items.filter { $0.matters == nil } }
    var rest: [PhoneMailItem] { mail.items.filter { $0.matters == false } }
  }

  enum Action: Equatable {
    case task
    case read(PhoneMail)
    case allowed(hasModel: Bool, mayNotify: Bool)
    case addressChanged(String)
    case passwordChanged(String)
    case hostChanged(String)
    case portChanged(String)
    case addTapped
    case added(String?)
    case checkTapped
    case checked
    case byItselfChanged(Bool)
    case restTapped
    case removeTapped(String)
    case removeConfirmed
    case removeCancelled
    case cancelTapped
    case disappeared
  }

  nonisolated private enum CancelID: Hashable, Sendable { case states, work }

  @Dependency(\.phoneMail) var client

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        return .merge(
          .run { [client] send in
            for await mail in await client.states() { await send(.read(mail)) }
          }
          .cancellable(id: CancelID.states, cancelInFlight: true),
          .run { [client] send in
            await send(.allowed(hasModel: await client.hasModel(), mayNotify: await client.mayNotify(false)))
          }
        )

      case let .read(mail):
        state.mail = mail
        return .none

      case let .allowed(hasModel, mayNotify):
        state.hasModel = hasModel
        state.mayNotify = mayNotify
        return .none

      case let .addressChanged(address):
        state.address = address
        return .none

      case let .passwordChanged(password):
        state.password = password
        return .none

      case let .hostChanged(host):
        state.host = host
        return .none

      case let .portChanged(port):
        state.port = port
        return .none

      case .addTapped:
        guard state.canAdd else { return .none }
        let address = state.address.trimmingCharacters(in: .whitespaces), password = state.password, server = state.server
        state.working = .adding
        state.problem = nil
        return .run { [client] send in
          await send(.added(await client.add(address, password, server.host, server.port)))
        }
        .cancellable(id: CancelID.work, cancelInFlight: true)

      case let .added(problem?):
        state.working = nil
        state.problem = problem
        return .none

      case .added(nil):
        state.address = ""
        state.password = ""
        state.host = ""
        state.port = "\(MailMaker.port)"
        // Its newest mails are here; the model reads them while the person looks.
        state.working = .checking
        return .run { [client] send in
          await client.sort()
          await send(.checked)
        }
        .cancellable(id: CancelID.work, cancelInFlight: true)

      case .checkTapped:
        guard state.working == nil, !state.mail.boxes.isEmpty else { return .none }
        state.working = .checking
        state.problem = nil
        return .run { [client] send in
          await client.check()
          await send(.checked)
        }
        .cancellable(id: CancelID.work, cancelInFlight: true)

      case .checked:
        state.working = nil
        return .none

      case let .byItselfChanged(on):
        return .run { [client] send in
          await client.checkByItself(on)
          await send(.allowed(hasModel: await client.hasModel(), mayNotify: await client.mayNotify(on)))
        }

      case .restTapped:
        state.showsRest.toggle()
        return .none

      case let .removeTapped(id):
        state.confirmingRemove = state.mail.boxes.first { $0.id == id }
        return .none

      case .removeCancelled:
        state.confirmingRemove = nil
        return .none

      case .removeConfirmed:
        guard let id = state.confirmingRemove?.id else { return .none }
        state.confirmingRemove = nil
        return .run { [client] _ in await client.remove(id) }

      case .cancelTapped:
        // What came in so far stays; the next look goes on from there.
        state.working = nil
        return .cancel(id: CancelID.work)

      case .disappeared:
        state.working = nil
        state.password = ""
        return .merge(.cancel(id: CancelID.work), .cancel(id: CancelID.states))
      }
    }
  }
}
