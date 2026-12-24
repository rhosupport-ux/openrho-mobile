import ComposableArchitecture
import Foundation

/// What a server offers beyond sessions: its MCP servers, skills and sign-ins,
/// read once for the server's own folder. Settings › Developer › Server
/// Details shows it as tiles; Settings › Skills and Settings › Connectors show
/// one list each. Reading, connecting, signing in and turning a skill on all
/// live here, so every page uses one piece.
@Reducer
struct ServerCapabilitiesFeature {
  /// Which page this state is for: the overview's tiles, or one list.
  enum Page: String, Equatable, Sendable {
    case overview, skills, connectors
  }

  /// What a tray shows: a tile's full list, or one MCP server.
  enum Tray: Hashable, Identifiable, Sendable {
    case mcp, accounts, skills
    case server(String)

    var id: String {
      switch self {
      case .mcp: "mcp"
      case .accounts: "accounts"
      case .skills: "skills"
      case let .server(name): "server:\(name)"
      }
    }
  }

  /// Why a list couldn't be read, each with its own next step.
  enum PageProblem: Equatable, Sendable {
    /// The computer didn't answer.
    case unreachable(String)
    /// OpenRho on the computer predates the route.
    case tooOld
    case other(String)

    /// One sentence under a list that is still showing.
    var sentence: String {
      switch self {
      case let .unreachable(name): "Couldn’t reach \(name). Check that it’s on and OpenRho is open."
      case .tooOld: "OpenRho there is too old for this. Update it, then try again."
      case let .other(message): message
      }
    }
  }

  /// What a Needs Sign-In row offers.
  enum SignInOption: Equatable, Sendable {
    case button
    case signInOnComputer
    case changeAtComputer
  }

  /// An integration sign-in in flight for an MCP server that needs one.
  struct SignIn: Equatable, Sendable {
    var mcp: String
    var integrationID: String
    var attempt: OpenCodeOAuthAttempt
  }

  @ObservableState
  struct State: Equatable {
    var server: OpenCodeServer
    var page: Page
    var capabilities: OpenCodeServerCapabilities?
    var isLoading = false
    var error: String?
    /// The typed reason a list is empty or unreadable on Skills and Connectors.
    var loadProblem: PageProblem?
    /// From away the computer answers only a phone it knows, and it doesn't
    /// know this one yet.
    var needsDoor = false
    /// MCP servers waiting on Connect, Retry, Disconnect or a sign-in: shown
    /// as connecting until the server answers.
    var changingMCP: Set<String> = []
    /// The switch's wish while a Connectors change runs.
    var wishedMCP: [String: Bool] = [:]
    /// The value the running Connectors call is sending, to settle the last wish.
    var sentMCP: [String: Bool] = [:]
    var mcpError: String?
    var tray: Tray?
    /// The MCP server a sign-in runs for, from the tap until it settles.
    var signingIn: String?
    var signIn: SignIn?
    /// The sign-in page shows a code to paste back (`code` mode).
    var awaitingCode = false
    /// Skills whose turn call runs now; a row is locked meanwhile.
    var changingSkills: Set<String> = []
    /// The switch's wish while a skill's call runs.
    var wishedSkills: [String: Bool] = [:]
    var skillError: String?
    /// The connector that waits for a yes and the phone's lock before it is Allowed.
    var allowing: String?
    @Presents var door: KeyDoorFeature.State?

    init(server: OpenCodeServer, page: Page = .overview) {
      self.server = server
      self.page = page
    }

    /// Through the relay: the door is the only way in, and a sign-in is done
    /// at the computer.
    var isAway: Bool { !server.relayPath.isEmpty }

    /// The server as the person sees it, carrying the switch's wish while a
    /// change runs. The overview keeps its old "Connecting…" for both ways.
    func displayed(_ mcp: OpenCodeMCPServer) -> OpenCodeMCPServer {
      guard changingMCP.contains(mcp.name) else { return mcp }
      var shown = mcp
      if page == .connectors, let wish = wishedMCP[mcp.name] {
        shown.status = wish ? .pending : .disabled
      } else {
        shown.status = .pending
      }
      return shown
    }

    var mcpServers: [OpenCodeMCPServer] { (capabilities?.mcpServers ?? []).map(displayed) }

    var skills: [OpenCodeAutocompleteSkill] { capabilities?.skills ?? [] }

    /// The switch's state for a skill, from the wish while its call runs.
    func skillIsOn(_ skill: OpenCodeAutocompleteSkill) -> Bool {
      wishedSkills[skill.id] ?? skill.on ?? true
    }

    /// Servers that need the person, as banners: sign-in first, then failures.
    var problems: [OpenCodeMCPServer] {
      let all = mcpServers
      return all.filter { if case .needsAuth = $0.status { true } else { false } }
        + all.filter { if case .failed = $0.status { true } else { false } }
    }

    /// What a Needs Sign-In row can do here: the button where today's code can
    /// sign in, the line at the computer from away or without an integration.
    func signInOption(_ mcp: OpenCodeMCPServer) -> SignInOption? {
      guard case .needsAuth = mcp.status else { return nil }
      if isAway { return .changeAtComputer }
      return mcp.integrationID == nil ? .signInOnComputer : .button
    }
  }

  @CasePathable
  enum Action: Equatable {
    case task
    /// The page left the screen (or its server changed): stop loading and
    /// any sign-in so nothing polls in the background.
    case disappeared
    case refreshPulled
    case loaded(OpenCodeServerCapabilities)
    case loadFailed(OpenCodeClientError)
    case trayChanged(Tray?)
    /// Connect an Off server, or Retry a failed one.
    case connectTapped(String)
    case disconnectTapped(String)
    /// The Connectors page's switch: on connects, off disconnects.
    case connectorToggled(name: String, on: Bool)
    /// What agents may do with a connector: shown at once, taken back if the computer refuses.
    case connectorChosen(name: String, may: OpenCodeMCPServer.May)
    /// Allowed from away: the person said yes, now the phone's own lock.
    case allowConfirmed(name: String)
    case allowCancelled
    case lockAnswered(name: String, PhoneLock.Answer)
    case signInTapped(String)
    case mcpChanged(name: String)
    case mcpChangeFailed(name: String, message: String)
    case signInStarted(SignIn)
    case signInFinished(name: String, OpenCodeOAuthStatus)
    case codeSubmitted(String)
    case codeCancelled
    /// A skill's switch: the last wish while its call runs wins.
    case skillToggled(id: String, on: Bool)
    case skillChanged(id: String, on: Bool)
    case skillChangeFailed(id: String, on: Bool, error: OpenCodeClientError)
    case doorTapped
    case door(PresentationAction<KeyDoorFeature.Action>)

    static func primaryAction(for mcp: OpenCodeMCPServer) -> Self? {
      switch mcp.status {
      case .needsAuth: .signInTapped(mcp.name)
      case .connected: .disconnectTapped(mcp.name)
      case .pending: nil
      default: .connectTapped(mcp.name)
      }
    }
  }

  nonisolated private enum CancelID: Hashable, Sendable {
    case load, signIn
    case skill(String)
  }

  /// How long a sign-in waits for the page to finish (`auto` mode).
  static let signInPollInterval: Duration = .seconds(2)
  static let signInPollLimit = 150

  /// One door for the page's life: it holds the meeting behind the six digits
  /// between two actions, and `body` is built anew for each.
  private let keyDoorFeature = KeyDoorFeature()

  @Dependency(\.openCodeClient) private var client
  @Dependency(\.openURL) private var openURL
  @Dependency(\.continuousClock) private var clock
  @Dependency(\.haptics) private var haptics
  @Dependency(\.phoneLock) private var phoneLock

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        guard state.capabilities == nil else { return .none }
        return load(&state)

      case .disappeared:
        state.isLoading = false
        let signIn = state.signIn
        if let name = state.signingIn {
          state.changingMCP.remove(name)
          state.signingIn = nil
        }
        state.signIn = nil
        state.awaitingCode = false
        let skills = state.changingSkills
        state.changingSkills = []
        state.wishedSkills = [:]
        state.wishedMCP = [:]
        state.sentMCP = [:]
        let server = state.server
        var cancel: Effect<Action> = .merge(.cancel(id: CancelID.load), .cancel(id: CancelID.signIn))
        for id in skills {
          cancel = .merge(cancel, .cancel(id: CancelID.skill(id)))
        }
        return .merge(
          cancel,
          .run { _ in
            guard let signIn else { return }
            try? await client.cancelIntegrationOAuth(server, signIn.integrationID, signIn.attempt.attemptID)
          }
        )

      case .refreshPulled:
        return load(&state)

      case let .loaded(capabilities):
        state.isLoading = false
        state.error = nil
        state.loadProblem = nil
        state.needsDoor = false
        if state.capabilities != capabilities { state.capabilities = capabilities }
        return .none

      case let .loadFailed(error):
        state.isLoading = false
        state.error = error.message
        state.needsDoor = error.isPhoneNotLetIn
        if state.needsDoor {
          state.capabilities = nil
          state.loadProblem = nil
        } else if state.page == .overview {
          state.loadProblem = nil
        } else {
          state.loadProblem = Self.problem(error, server: state.server)
        }
        return .none

      case let .trayChanged(tray):
        if state.tray != tray { state.tray = tray }
        return .none

      case let .connectTapped(name):
        return setConnected(&state, name, true)

      case let .disconnectTapped(name):
        return setConnected(&state, name, false)

      case let .connectorToggled(name, on):
        if state.changingMCP.contains(name) {
          state.wishedMCP[name] = on
          return .none
        }
        guard let mcp = state.capabilities?.mcpServers.first(where: { $0.name == name }) else { return .none }
        switch mcp.status {
        case .connected where !on, .disabled where on, .unknown where on:
          return setConnected(&state, name, on)
        default:
          return .none
        }

      case let .connectorChosen(name, may):
        guard may != .reads, !state.changingMCP.contains(name),
          let now = state.capabilities?.mcpServers.first(where: { $0.name == name })?.may, now != may
        else { return .none }
        if state.isAway, may == .allow {
          state.allowing = name
          return .none
        }
        return choose(&state, name, may)

      case .allowCancelled:
        state.allowing = nil
        return .none

      case let .allowConfirmed(name):
        state.allowing = nil
        state.mcpError = nil
        let reason = "Allow \(ServerBrand.mcp(name).name)"
        return .run { send in
          await send(.lockAnswered(name: name, phoneLock.open(reason)))
        }

      case let .lockAnswered(name, answer):
        switch answer {
        case .opened: return choose(&state, name, .allow)
        case .stayedShut: return .none
        case .noLock:
          state.mcpError = "This phone has no passcode. Set one in iOS Settings, then choose Allowed again."
          return .none
        }

      case let .signInTapped(name):
        if state.isAway {
          state.mcpError = "Sign in on \(state.server.friendlyName)"
          return .run { _ in await haptics.play(.error) }
        }
        guard !state.changingMCP.contains(name), state.signingIn == nil else { return .none }
        guard let integrationID = state.capabilities?.mcpServers.first(where: { $0.name == name })?.integrationID else {
          // No integration to sign in with: connecting runs the server's own auth.
          return setConnected(&state, name, true)
        }
        state.changingMCP.insert(name)
        state.signingIn = name
        state.mcpError = nil
        let server = state.server
        return .merge(
          .run { _ in await haptics.play(.tap) },
          .run { send in
            do throws(OpenCodeClientError) {
              let attempt = try await client.startIntegrationOAuth(server, integrationID)
              await send(.signInStarted(SignIn(mcp: name, integrationID: integrationID, attempt: attempt)))
            } catch {
              await send(.signInFinished(name: name, .failed(error.message)))
            }
          }
          .cancellable(id: CancelID.signIn, cancelInFlight: true)
        )

      case let .signInStarted(signIn):
        state.signIn = signIn
        let server = state.server
        let open: Effect<Action> = .run { _ in await openURL(signIn.attempt.url) }
        guard signIn.attempt.mode == .auto else {
          state.awaitingCode = true
          return open
        }
        return .merge(
          open,
          .run { send in
            let status = await NetworkRetry.$policy.withValue(.once) {
              await poll(server, signIn)
            }
            await send(.signInFinished(name: signIn.mcp, status))
          }
          .cancellable(id: CancelID.signIn, cancelInFlight: true)
        )

      case let .codeSubmitted(code):
        guard let signIn = state.signIn, state.awaitingCode else { return .none }
        state.awaitingCode = false
        let server = state.server
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return .run { send in
          do throws(OpenCodeClientError) {
            try await client.completeIntegrationOAuth(server, signIn.integrationID, signIn.attempt.attemptID, trimmed)
            await send(.signInFinished(name: signIn.mcp, .complete))
          } catch {
            await send(.signInFinished(name: signIn.mcp, .failed(error.message)))
          }
        }
        .cancellable(id: CancelID.signIn, cancelInFlight: true)

      case .codeCancelled:
        guard let signIn = state.signIn else { return .none }
        state.awaitingCode = false
        state.signIn = nil
        state.signingIn = nil
        state.changingMCP.remove(signIn.mcp)
        let server = state.server
        return .merge(
          .cancel(id: CancelID.signIn),
          .run { _ in try? await client.cancelIntegrationOAuth(server, signIn.integrationID, signIn.attempt.attemptID) }
        )

      case let .signInFinished(name, status):
        state.signIn = nil
        state.signingIn = nil
        state.awaitingCode = false
        guard status == .complete else {
          state.changingMCP.remove(name)
          AppLog.network.notice("MCP sign-in ended without completing")
          state.mcpError = "Couldn’t sign in to \(name)"
          return .none
        }
        return changeConnection(state.server, name, true)

      case let .mcpChanged(name):
        if state.page == .connectors,
          let sent = state.sentMCP[name],
          let wish = state.wishedMCP[name],
          wish != sent
        {
          state.sentMCP[name] = wish
          return changeConnection(state.server, name, wish)
        }
        state.changingMCP.remove(name)
        state.wishedMCP[name] = nil
        state.sentMCP[name] = nil
        return load(&state)

      case let .mcpChangeFailed(name, message):
        state.changingMCP.remove(name)
        state.wishedMCP[name] = nil
        state.sentMCP[name] = nil
        AppLog.network.notice("MCP connection change failed: \(message.count) chars")
        state.mcpError = "Couldn’t change \(name)"
        return load(&state)

      case let .skillToggled(id, on):
        guard let skill = state.capabilities?.skills.first(where: { $0.id == id }), skill.on != nil else {
          return .none
        }
        state.skillError = nil
        state.wishedSkills[id] = on
        guard !state.changingSkills.contains(id) else { return .none }
        state.changingSkills.insert(id)
        return .merge(
          .run { _ in await haptics.play(.tap) },
          setSkill(&state, id, on)
        )

      case let .skillChanged(id, on):
        if var capabilities = state.capabilities,
          let index = capabilities.skills.firstIndex(where: { $0.id == id })
        {
          capabilities.skills[index].on = on
          state.capabilities = capabilities
        }
        if let wish = state.wishedSkills[id], wish != on {
          return setSkill(&state, id, wish)
        }
        state.wishedSkills[id] = nil
        state.changingSkills.remove(id)
        return .run { _ in await haptics.play(.success) }

      case let .skillChangeFailed(id, on, error):
        let name = state.capabilities?.skills.first(where: { $0.id == id })?.name ?? id
        state.wishedSkills[id] = nil
        state.changingSkills.remove(id)
        if error.statusCode == 404 {
          state.skillError = "This skill is gone"
          return .merge(
            .run { _ in await haptics.play(.error) },
            load(&state)
          )
        }
        state.skillError = "Couldn’t turn \(name) \(on ? "on" : "off")"
        return .run { _ in await haptics.play(.error) }

      case .doorTapped:
        guard state.needsDoor, state.door == nil else { return .none }
        state.door = KeyDoorFeature.State(server: state.server)
        return .run { _ in await haptics.play(.tap) }

      case .door(.presented(.finished)):
        let server = state.server
        state.door = nil
        return .merge(.cancel(id: KeyDoorFeature.CancelID(server)), load(&state))

      case .door(.presented(.closed)):
        let wasIn = state.door?.isIn == true
        state.door = nil
        let cancel = Effect<Action>.cancel(id: KeyDoorFeature.CancelID(state.server))
        return wasIn ? .merge(cancel, load(&state)) : cancel

      case .door:
        return .none
      }
    }
    .ifLet(\.$door, action: \.door) {
      keyDoorFeature
    }
  }

  /// Shown at once, and taken back if the computer refuses.
  private func choose(_ state: inout State, _ name: String, _ may: OpenCodeMCPServer.May) -> Effect<Action> {
    guard let index = state.capabilities?.mcpServers.firstIndex(where: { $0.name == name }) else { return .none }
    state.capabilities?.mcpServers[index].may = may
    state.mcpError = nil
    let server = state.server
    return .merge(
      .run { _ in await haptics.play(.tap) },
      .run { send in
        do throws(OpenCodeClientError) {
          try await client.setConnectorMay(server, name, may)
        } catch {
          await send(.mcpChangeFailed(name: name, message: error.message))
        }
      }
    )
  }

  private func setConnected(_ state: inout State, _ name: String, _ connected: Bool) -> Effect<Action> {
    guard !state.changingMCP.contains(name) else {
      if state.page == .connectors { state.wishedMCP[name] = connected }
      return .none
    }
    state.changingMCP.insert(name)
    if state.page == .connectors {
      state.wishedMCP[name] = connected
      state.sentMCP[name] = connected
    }
    state.mcpError = nil
    return .merge(
      .run { _ in await haptics.play(.tap) },
      changeConnection(state.server, name, connected)
    )
  }

  private func changeConnection(_ server: OpenCodeServer, _ name: String, _ connected: Bool) -> Effect<Action> {
    .run { send in
      do throws(OpenCodeClientError) {
        try await client.setMCPConnected(server, name, connected)
        await send(.mcpChanged(name: name))
      } catch {
        await send(.mcpChangeFailed(name: name, message: error.message))
      }
    }
  }

  private func setSkill(_ state: inout State, _ id: String, _ on: Bool) -> Effect<Action> {
    let server = state.server
    return .run { send in
      do throws(OpenCodeClientError) {
        try await client.setSkillEnabled(server, id, on)
        await send(.skillChanged(id: id, on: on))
      } catch {
        await send(.skillChangeFailed(id: id, on: on, error: error))
      }
    }
    .cancellable(id: CancelID.skill(id))
  }

  private func poll(_ server: OpenCodeServer, _ signIn: SignIn) async -> OpenCodeOAuthStatus {
    for _ in 0..<Self.signInPollLimit {
      do {
        try await clock.sleep(for: Self.signInPollInterval)
        let status = try await client.integrationOAuthStatus(server, signIn.integrationID, signIn.attempt.attemptID)
        if status != .pending { return status }
      } catch is CancellationError {
        return .expired
      } catch {
        continue
      }
    }
    return .expired
  }

  private func load(_ state: inout State) -> Effect<Action> {
    state.isLoading = true
    state.error = nil
    state.loadProblem = nil
    state.needsDoor = false
    let server = state.server
    let page = state.page
    return .run { send in
      do throws(OpenCodeClientError) {
        let capabilities: OpenCodeServerCapabilities
        switch page {
        case .overview:
          capabilities = try await client.serverCapabilities(server)
        case .skills:
          capabilities = OpenCodeServerCapabilities(
            location: nil, mcpServers: [], skills: try await client.skills(server, nil), accounts: []
          )
        case .connectors:
          capabilities = OpenCodeServerCapabilities(
            location: nil, mcpServers: try await client.mcpServers(server), skills: [], accounts: []
          )
        }
        await send(.loaded(capabilities))
      } catch {
        await send(.loadFailed(error))
      }
    }
    .cancellable(id: CancelID.load, cancelInFlight: true)
  }

  private static func problem(_ error: OpenCodeClientError, server: OpenCodeServer) -> PageProblem {
    if error.statusCode == 404 || error.isUnsupported || error.refusal == "machine_scope" {
      return .tooOld
    }
    if error.statusCode == nil || error.transport != nil {
      return .unreachable(server.friendlyName)
    }
    return .other(error.message)
  }
}

extension OpenCodeMCPServer.May {
  /// The computer's own words for the choice.
  var words: String {
    switch self {
    case .allow: "Allowed"
    case .ask: "Ask"
    case .never: "Never"
    case .reads: "Reads"
    }
  }
}

extension OpenCodeMCPServer.Status {
  /// The words agreed with the other phone: Ready, Connecting, Needs Sign-In,
  /// Off, Couldn’t Connect. The overview keeps its own `title`.
  var connectorWords: String {
    switch self {
    case .connected: "Ready"
    case .pending: "Connecting"
    case .needsAuth: "Needs Sign-In"
    case .disabled: "Off"
    case .failed, .unknown: "Couldn’t Connect"
    }
  }

  /// The switch is on for Ready and Connecting.
  var connectorSwitchOn: Bool {
    switch self {
    case .connected, .pending: true
    default: false
    }
  }
}

extension OpenCodeMCPServer {
  /// Why a row couldn't connect, for the tap that shows it.
  var connectorReason: String? {
    switch status {
    case let .failed(error), let .needsAuth(error):
      error.isEmpty ? nil : error
    case let .unknown(raw):
      raw.isEmpty ? nil : "The computer didn’t say what this connector is."
    default:
      nil
    }
  }
}
