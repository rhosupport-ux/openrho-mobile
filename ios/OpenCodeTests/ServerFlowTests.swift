// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Server Flow (OC-582, graduated in p217): switching servers from
/// the drawer at once, going back on its own, and the session's pill.
@MainActor
struct ServerFlowTests {
  private let snapshot = OpenCodeHomeSnapshot(projects: [], sessions: [], activeSessionIDs: [])
  private let laptop = OpenCodeServer(url: "http://192.168.1.20:4096", username: "opencode", password: "a", name: "Laptop")
  private let studio = OpenCodeServer(url: "http://10.0.0.4:4096", username: "opencode", password: "b", name: "Studio")

  private func connectedState() -> AppFeature.State {
    var state = AppFeature.State()
    state.connection = .connected
    state.home = HomeFeature.State(server: laptop, snapshot: snapshot)
    state.load(laptop)
    state.$savedServer.withLock { $0 = laptop }
    state.$savedServers.withLock { $0 = [laptop, studio] }
    return state
  }

  private func store(
    _ state: AppFeature.State,
    clock: TestClock<Duration> = TestClock(),
    _ client: (inout OpenCodeClient) -> Void
  ) -> TestStoreOf<AppFeature> {
    TestStore(initialState: state) { AppFeature() } withDependencies: {
      $0.continuousClock = clock
      client(&$0.openCodeClient)
    }
  }

  /// Sends the switch to Studio, which the drawer shows from the start.
  private func switchToStudio(_ store: TestStoreOf<AppFeature>, attempt: Int = 1) async {
    await store.send(.home(.serverSwitchTapped(studio))) {
      $0.returnServer = self.laptop
      $0.home?.switchingTo = self.studio
      $0.load(self.studio)
      $0.connection = .connecting
      $0.connectionGeneration = attempt
      $0.connectionAttempt = .init(id: attempt, server: self.studio, switchesBack: true)
    }
  }

  /// Back on the laptop's Home, as it was, with a note when it went back on its own.
  private func switchedBack(_ state: inout AppFeature.State, reason: ServerSwitchNote.Reason?) {
    state.connectionAttempt = nil
    state.connection = .connected
    state.returnServer = nil
    state.load(laptop)
    state.home?.switchingTo = nil
    if let reason {
      let note = ServerSwitchNote(server: studio, returnedTo: "Laptop", reason: reason)
      state.home?.serverSwitchNote = note
      state.home?.serverReachability[studio.persistenceID] = note.reachability
    }
  }

  // MARK: Switching

  @Test
  func aSwitchThatAnswersSwapsHomeAndStopsTheTimeout() async {
    let (snapshots, continuation) = AsyncStream<OpenCodeHomeSnapshot>.makeStream()
    var state = connectedState()
    state.home?.serverReachability[studio.persistenceID] = .unreachable
    let store = store(state) {
      $0.health = { _ in }
      $0.homeSnapshot = { _ throws(OpenCodeClientError) in
        for await snapshot in snapshots { return snapshot }
        throw OpenCodeClientError(message: "Cancelled")
      }
    }
    await switchToStudio(store)
    await store.receive(\.healthResponse) {
      $0.connection = .loadingHome(self.studio)
      $0.$savedServer.withLock { $0 = self.studio }
      $0.$savedServers.withLock { $0 = [self.studio, self.laptop] }
    }
    continuation.yield(snapshot)
    continuation.finish()
    await store.receive(\.homeResponse) {
      $0.connection = .connected
      $0.connectionAttempt = nil
      $0.returnServer = nil
      // It answered: the menu no longer calls it unreachable.
      $0.home = HomeFeature.State(server: self.studio, snapshot: self.snapshot)
      $0.$cachedHomeSnapshots.withLock {
        $0[self.studio.persistenceID] = .init(
          serverID: self.studio.persistenceID, snapshot: self.snapshot, capturedAt: Date(timeIntervalSince1970: 0)
        )
      }
    }
  }

  @Test
  func aSwitchThatDoesNotAnswerGoesBackOnItsOwn() async {
    let clock = TestClock()
    let store = store(connectedState(), clock: clock) {
      $0.health = { _ in
        // Never answers until the switch gives up on it.
        try? await Task.sleep(for: .seconds(3600))
      }
    }
    await switchToStudio(store)
    await clock.advance(by: .seconds(ServerFlowTunables.timeout.value))
    await store.receive(\.serverSwitchTimedOut) {
      self.switchedBack(&$0, reason: .timedOut(ServerFlowTunables.timeout.value))
    }
    #expect(store.state.home?.serverSwitchNote?.title == "Switched back to Laptop")
    #expect(store.state.home?.serverSwitchNote?.detail == "Studio didn’t answer in 8 s")
    #expect(store.state.home?.serverSwitchNote?.action == "Try Again")
  }


  /// Session List Options: a switch that goes back on its own leaves the draft
  /// where it was written.
  @Test
  func aSwitchThatGoesBackKeepsTheDraftOnTheComputerItCameFrom() async {
    let clock = TestClock()
    var state = connectedState()
    state.home?.sessionDetail = SessionFeature.State(server: laptop, draftProject: nil, projects: [])
    state.home?.sessionDetail?.draft = "Half typed"
    let store = store(state, clock: clock) {
      $0.health = { _ in
        try? await Task.sleep(for: .seconds(3600))
      }
    }
    await switchToStudio(store)
    await clock.advance(by: .seconds(ServerFlowTunables.timeout.value))
    await store.receive(\.serverSwitchTimedOut) {
      self.switchedBack(&$0, reason: .timedOut(ServerFlowTunables.timeout.value))
    }
    #expect(store.state.home?.server.persistenceID == laptop.persistenceID)
    #expect(store.state.home?.sessionDetail?.draft == "Half typed", "The draft is still there on the computer it came from")
  }

  /// A new chat's other computer: the new chat waits for the switch, and is
  /// forgotten when the switch goes back.
  @Test
  func aNewChatOnAnotherComputerIsForgottenWhenTheSwitchGoesBack() async {
    let clock = TestClock()
    let store = store(connectedState(), clock: clock) {
      $0.health = { _ in
        try? await Task.sleep(for: .seconds(3600))
      }
    }
    await store.send(.home(.newSessionOnServerTapped(studio))) {
      $0.pendingSystemAction = SystemAction(serverKey: SessionDirectory.serverKey(for: self.studio.persistenceID), destination: .draft(projectID: nil))
      $0.returnServer = self.laptop
      $0.home?.switchingTo = self.studio
      $0.load(self.studio)
      $0.connection = .connecting
      $0.connectionGeneration = 1
      $0.connectionAttempt = .init(id: 1, server: self.studio, switchesBack: true)
    }
    await clock.advance(by: .seconds(ServerFlowTunables.timeout.value))
    await store.receive(\.serverSwitchTimedOut) {
      self.switchedBack(&$0, reason: .timedOut(ServerFlowTunables.timeout.value))
      $0.pendingSystemAction = nil
    }
  }

  /// Session List Options: a new chat's computer row switches with the existing
  /// switch, and the draft is saved on the computer it leaves.
  @Test
  func aNewChatsComputerRowSavesTheDraftOnTheComputerItLeaves() async {
    let persistence = ComposerPersistence.inMemory(debounce: .seconds(60))
    await withDependencies {
      $0.defaultAppStorage = .inMemory
      $0.defaultFileStorage = .inMemory
    } operation: {
      var state = HomeFeature.State(server: laptop, snapshot: snapshot)
      state.sessionDetail = SessionFeature.State(server: laptop, draftProject: nil, projects: [])
      state.sessionDetail?.draft = "Half typed"
      let store = TestStore(initialState: state) {
        HomeFeature()
      } withDependencies: {
        $0.composerPersistence = persistence
      }
      store.exhaustivity = .off(showSkippedAssertions: false)
      await store.send(.sessionDetail(.presented(.delegate(.switchServer(studio)))))
      await store.receive(\.newSessionOnServerTapped, studio)
      await store.skipInFlightEffects(strict: false)
      #expect(persistence.loadDraft(serverID: laptop.persistenceID, sessionID: nil)?.draft.text == "Half typed")
      #expect(persistence.loadDraft(serverID: studio.persistenceID, sessionID: nil) == nil, "Nothing is written on the other computer")
    }
  }
  @Test
  func anUnreachableServerGoesBackAndIsMarkedInTheMenu() async {
    let store = store(connectedState()) {
      $0.health = { _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "Offline") }
    }
    await switchToStudio(store)
    await store.receive(\.healthResponse) {
      self.switchedBack(&$0, reason: .unreachable)
    }
    let home = store.state.home!
    #expect(home.server == laptop, "the Home it left, sessions and all")
    #expect(ServerMenuStatus.of(
      studio, current: laptop, status: home.connectionStatus, credentialsRejected: false,
      switchingTo: nil, reachability: home.serverReachability
    ) == .unreachable)
  }

  @Test
  func aRejectedSignInGoesBackAndOffersPairAgain() async {
    let store = store(connectedState()) {
      $0.health = { _ throws(OpenCodeClientError) in
        throw OpenCodeClientError(message: "Unauthorized", statusCode: 401)
      }
    }
    await switchToStudio(store)
    await store.receive(\.healthResponse) {
      self.switchedBack(&$0, reason: .signInFailed)
    }
    #expect(store.state.home?.serverSwitchNote?.action == "Pair Again")
    #expect(store.state.home?.serverSwitchNote?.detail == "Couldn’t sign in to Studio")

    await store.send(.home(.serverSwitchNoteActionTapped)) {
      $0.home?.serverSwitchNote = nil
    }
    await store.receive(\.home.pairServerRequested) {
      $0.isScanningPairingCode = true
    }
  }

  @Test
  func aFailedSessionsReadGoesBackAndKeepsTheLaptopSaved() async {
    let (failure, fail) = AsyncStream<Void>.makeStream()
    let store = store(connectedState()) {
      $0.health = { _ in }
      $0.homeSnapshot = { _ throws(OpenCodeClientError) in
        for await _ in failure {}
        throw OpenCodeClientError(message: "Offline")
      }
    }
    await switchToStudio(store)
    await store.receive(\.healthResponse) {
      $0.connection = .loadingHome(self.studio)
      $0.$savedServer.withLock { $0 = self.studio }
      $0.$savedServers.withLock { $0 = [self.studio, self.laptop] }
    }
    fail.finish()
    await store.receive(\.homeResponse) {
      self.switchedBack(&$0, reason: .unreachable)
      // The laptop is the server to reopen again.
      $0.$savedServer.withLock { $0 = self.laptop }
    }
  }

  @Test
  func pickingTheServerInUseMidSwitchTurnsBackWithoutANote() async {
    let store = store(connectedState()) {
      $0.health = { _ in try? await Task.sleep(for: .seconds(3600)) }
    }
    await switchToStudio(store)
    // Picking Studio again changes nothing.
    await store.send(.home(.serverSwitchTapped(studio)))
    await store.send(.home(.serverSwitchTapped(laptop))) {
      self.switchedBack(&$0, reason: nil)
    }
  }

  @Test
  func tryAgainSwitchesToTheServerAgain() async {
    let clock = TestClock()
    let store = store(connectedState(), clock: clock) {
      $0.health = { _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "Offline") }
    }
    await switchToStudio(store)
    await store.receive(\.healthResponse) {
      self.switchedBack(&$0, reason: .unreachable)
    }
    await store.send(.home(.serverSwitchNoteActionTapped)) {
      $0.home?.serverSwitchNote = nil
    }
    await store.receive(\.home.serverSwitchTapped) {
      $0.returnServer = self.laptop
      $0.home?.switchingTo = self.studio
      $0.load(self.studio)
      $0.connection = .connecting
      $0.connectionGeneration = 2
      $0.connectionAttempt = .init(id: 2, server: self.studio, switchesBack: true)
    }
    await store.receive(\.healthResponse) {
      self.switchedBack(&$0, reason: .unreachable)
    }
  }

  @Test
  func theNoteIsSeenOnceWithTheDrawer() async {
    var home = HomeFeature.State(server: laptop, snapshot: snapshot)
    home.isDrawerOpen = true
    home.serverSwitchNote = ServerSwitchNote(server: studio, returnedTo: "Laptop", reason: .unreachable)
    let store = TestStore(initialState: home) { HomeFeature() }
    await store.send(.sessionDrawerArrived(isOpen: false)) {
      $0.isDrawerOpen = false
      $0.serverSwitchNote = nil
    }
  }

  // MARK: Copy

  @Test
  func theMenuShowsEachServersStatusAsAGlyphAndAWord() {
    func status(
      _ server: OpenCodeServer,
      _ connection: HomeFeature.State.ConnectionStatus = .connected,
      rejected: Bool = false,
      switchingTo: OpenCodeServer? = nil,
      reachability: [String: ServerReachability] = [:]
    ) -> ServerMenuStatus? {
      .of(server, current: laptop, status: connection, credentialsRejected: rejected,
          switchingTo: switchingTo, reachability: reachability)
    }
    #expect(status(laptop) == .connected)
    #expect(status(laptop, .reconnecting) == .connecting)
    #expect(status(laptop, .disconnected) == .unreachable)
    #expect(status(laptop, .disconnected, rejected: true) == .signInFailed)
    #expect(status(studio) == nil, "nothing known yet")
    #expect(status(studio, switchingTo: studio) == .connecting)
    #expect(status(studio, reachability: [studio.persistenceID: .signInFailed]) == .signInFailed)
    let all: [ServerMenuStatus] = [.connected, .connecting, .unreachable, .signInFailed]
    #expect(all.map(\.title) == ["Connected", "Connecting…", "Unreachable", "Sign-in failed"])
  }

  @Test
  func thePillSaysWhatTheConnectionIsDoing() {
    func notice(
      _ status: HomeFeature.State.ConnectionStatus,
      rejected: Bool = false,
      error: String? = nil,
      switching: Bool = false
    ) -> ServerConnectionNotice? {
      ServerConnectionNotice(
        status: status, credentialsRejected: rejected, errorMessage: error, server: studio, isSwitching: switching
      )
    }
    #expect(notice(.connected) == nil)
    #expect(notice(.disconnected, switching: true) == nil, "the drawer shows a switch")

    let reconnecting = notice(.reconnecting)
    #expect(reconnecting?.title == "Reconnecting to Studio…")
    #expect(reconnecting?.action == nil)
    #expect(reconnecting?.primary == .retry)
    var inGrace = HomeConnectionFeature.State(server: studio)
    inGrace.connectionStatus = .reconnecting
    let early = ServerConnectionNotice(
      status: inGrace.displayedStatus, credentialsRejected: false, errorMessage: nil, server: studio, isSwitching: false
    )
    #expect(early == nil, "a reconnect waits out its grace before the pill shows")
    inGrace.showsRecovery = true
    #expect(inGrace.displayedStatus == .reconnecting)

    let failed = notice(.disconnected, error: "Tailscale is off")
    #expect(failed?.title == "Couldn’t connect to Studio")
    #expect(failed?.detail == "Tailscale is off")
    #expect(failed?.action == "Try Again")
    #expect(failed?.primary == .retry)
    #expect(notice(.disconnected, error: "Couldn’t connect to the server")?.detail == nil, "no title said twice")
    #expect(notice(.disconnected, error: "The server returned HTTP 500.")?.detail == nil)
    #expect(notice(.disconnected, error: "The operation couldn’t be completed. (NSURLErrorDomain error -1005.)")?.detail == nil)

    var failedApp = AppFeature.State()
    failedApp.connection = .failed(message: "Offline", context: .init(server: studio, phase: .connect, attempt: 1))
    #expect(failedApp.failureTitle(defaultPhase: .connect) == "Couldn’t Connect to Studio")
    failedApp.connection = .failed(message: "Offline", context: nil)
    #expect(failedApp.connectFailureTitle == "Couldn’t Connect to Your Computer")
    failedApp.connection = .failed(message: "Offline", phase: .pair, context: nil)
    #expect(failedApp.failureTitle(defaultPhase: .connect) == "Couldn’t Pair")
    #expect(AppFeature.State().failureTitle(defaultPhase: .pair) == "Couldn’t Pair")

    let now = Date(timeIntervalSince1970: 1_000_000)
    func away(_ reason: ServerAbsence.Reason, seen: TimeInterval? = 7_200, rejected: Bool = false) -> ServerConnectionNotice? {
      ServerConnectionNotice(
        status: .disconnected, credentialsRejected: rejected, errorMessage: nil, server: studio, isSwitching: false,
        absence: ServerAbsence(reason: reason, lastSeen: seen.map { now.addingTimeInterval(-$0) }), now: now
      )
    }
    #expect(away(.closed)?.title == "OpenRho is closed on Studio")
    #expect(away(.closed)?.detail == "Last seen 2 hours ago")
    #expect(away(.closed, seen: -3)?.detail == "Last seen just now")
    #expect(away(.switchedOff)?.title == "Phone access is off on Studio")
    #expect(away(.lost)?.title == "Studio is off or has no internet")
    #expect(away(.notConnected, seen: nil)?.title == "Studio isn’t connected")
    #expect(away(.notConnected, seen: nil)?.detail == "OpenRho may be closed there")
    #expect(away(.noInternet)?.title == "You have no internet")
    #expect(away(.noInternet)?.detail == "Your chats are still here to read")
    #expect(away(.closed)?.action == "Try Again")
    #expect(away(.closed)?.primary == .retry)
    #expect(away(.closed, rejected: true)?.kind == .signInFailed, "a refused sign-in comes first")

    let signIn = notice(.disconnected, rejected: true, error: "Unauthorized")
    #expect(signIn?.title == "Couldn’t sign in to Studio")
    #expect(signIn?.detail == nil)
    #expect(signIn?.action == "Pair Again")
    #expect(signIn?.primary == .pairAgain)

    let account = OpenCodeServer(
      url: "https://cloud.test/v1/machines/m1/c",
      username: "",
      password: "",
      headers: [.init(name: "Authorization", value: "Bearer rho_session_1")]
    )
    let refused = ServerConnectionNotice(
      status: .disconnected,
      credentialsRejected: true,
      errorMessage: "Unauthorized",
      server: account,
      isSwitching: false
    )
    #expect(refused?.action == "Sign In", "a computer from the account has nothing to pair")
    #expect(refused?.primary == .signIn)
    #expect(ServerSwitchNote(server: account, returnedTo: "Laptop", reason: .signInFailed).action == "Sign In")
    #expect(ServerSwitchNote(server: account, returnedTo: "Laptop", reason: .unreachable).action == "Try Again")
  }

  // MARK: Drawer list

  @Test
  func aRowNamesItsModelAsTheComputerDoesOrFromItsID() {
    func chat(_ id: String, _ model: OpenCodeModelRef?) -> OpenCodeSession {
      OpenCodeSession(id: id, title: id, projectID: "p", directory: "/p", updatedAt: .distantPast, model: model)
    }
    var filled = snapshot
    filled.sessions = [
      chat("a", OpenCodeModelRef(id: "claude-opus-5-5", providerID: "anthropic", variant: "high")),
      chat("b", OpenCodeModelRef(id: "gpt-5-6-luna", providerID: "openai")),
      chat("c", nil),
    ]
    let inputs = DrawerListInputs(
      selectedSessionID: nil, reducedMotion: false, increasedContrast: false,
      isDrawerVisible: true, customBottom: false, hardBottomEdge: false, topGap: 0, bottomGap: 0,
      style: DrawerListStyle(),
      modelNamesByServer: [laptop.persistenceID: ModelDisplayNames(models: [OpenCodeModel(modelID: "claude-opus-5-5", providerID: "anthropic", name: "Claude Opus 5.5")])]
    )
    var rows = DrawerListModel.build(
      state: HomeFeature.State(server: laptop, snapshot: filled), inputs: inputs,
      liftedID: nil, catchUpMounted: false, whatsNewMounted: false
    ).rows
    #expect(rows["a"]?.model == "Opus 5.5")
    #expect(rows["b"]?.model == "GPT 5.6 Luna")
    #expect(rows["c"]?.model == nil)
    rows["a"]?.state = .works
    #expect(rows["a"]?.detail == "Working · p · Opus 5.5")
    // What became of its work stands last, and takes the place of the words that say the same.
    rows["a"]?.sign = .needsWork
    #expect(rows["a"]?.detail == "Working · p · Opus 5.5 · Needs Work")
    rows["a"]?.state = AgentState(name: .pullRequestOpen)
    #expect(rows["a"]?.detail == "p · Opus 5.5 · Needs Work")
    rows["a"]?.session.startedBy = "Shop"
    #expect(rows["a"]?.detail == "p · Started by Shop · Opus 5.5 · Needs Work")
    var home = HomeFeature.State(server: laptop, snapshot: filled)
    home.pushedSigns = ["b": .merged]
    let merged = DrawerListModel.build(state: home, inputs: inputs, liftedID: nil, catchUpMounted: false, whatsNewMounted: false).rows["b"]
    #expect(merged?.detail == "p · GPT 5.6 Luna · Merged")
  }

  @Test
  func aServerReadForTheFirstTimeShowsGreyRowsUntilItAnswersOrIsOutOfReach() {
    var home = HomeFeature.State(server: laptop, snapshot: snapshot, loaded: false)
    let inputs = DrawerListInputs(
      selectedSessionID: nil, reducedMotion: false, increasedContrast: false,
      isDrawerVisible: true, customBottom: false, hardBottomEdge: false, topGap: 0, bottomGap: 0,
      style: DrawerListStyle()
    )
    func recents() -> [DrawerListItem]? {
      DrawerListModel.build(state: home, inputs: inputs, liftedID: nil, catchUpMounted: false, whatsNewMounted: false).sections[.recents]
    }
    #expect(recents() == (0..<DrawerListModel.ghostCount).map(DrawerListItem.ghost))
    home.connection.connectionStatus = .disconnected
    #expect(recents()?.contains(where: \.isGhost) != true, "nothing is coming")
    home.connection.connectionStatus = .connected
    home.snapshotLoaded = true
    #expect(recents()?.first == .empty)
  }

  @Test
  func ghostRowsHoldTheListUntilTheServerAnswers() {
    var home = HomeFeature.State(server: laptop, snapshot: snapshot)
    home.switchingTo = studio
    home.serverSwitchNote = ServerSwitchNote(server: studio, returnedTo: "Laptop", reason: .unreachable)
    var inputs = DrawerListInputs(
      selectedSessionID: nil, reducedMotion: false, increasedContrast: false,
      isDrawerVisible: true, customBottom: false, hardBottomEdge: false, topGap: 0, bottomGap: 0,
      style: DrawerListStyle()
    )
    inputs.serverSwap = ServerSwapTarget(current: laptop, switchingTo: studio, servers: [laptop, studio])
    let connecting = DrawerListModel.build(state: home, inputs: inputs, liftedID: nil, catchUpMounted: false, whatsNewMounted: false)
    #expect(connecting.serverID == studio.persistenceID, "the drawer shows the server picked from the start")
    #expect(connecting.sections[.recents] == [.header(.recents)] + (0..<DrawerListModel.ghostCount).map(DrawerListItem.ghost))

    home.switchingTo = nil
    inputs.serverSwap = ServerSwapTarget(current: laptop, switchingTo: nil, servers: [laptop, studio])
    let back = DrawerListModel.build(state: home, inputs: inputs, liftedID: nil, catchUpMounted: false, whatsNewMounted: false)
    #expect(back.serverID == laptop.persistenceID)
    #expect(back.sections[.top]?.first == .serverNote)

    // Off, the list is today's.
    inputs.serverSwap = nil
    let off = DrawerListModel.build(state: home, inputs: inputs, liftedID: nil, catchUpMounted: false, whatsNewMounted: false)
    #expect(off.sections[.top]?.contains(.serverNote) != true)
  }
}
