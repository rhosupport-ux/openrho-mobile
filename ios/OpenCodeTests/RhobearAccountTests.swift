import ComposableArchitecture
import Foundation
import Synchronization
import Testing
@testable import OpenCode

/// The RHOBEAR account: the cloud's contract, a signed-in computer's address,
/// the sign-in's way out and back, and what a sign-out forgets.
@MainActor
struct RhobearAccountTests {
  private let account = RhobearAccount(token: "session", email: "ada@example.com", signedInWith: "google")
  private let studio = RhobearMachine(id: "m1", name: "Studio", os: "darwin", online: true)
  private let laptop = OpenCodeServer(url: "http://192.168.1.20:4096", username: "opencode", password: "a", name: "Laptop")

  private nonisolated final class Requests: Sendable {
    let all = Mutex<[URLRequest]>([])
  }

  private func client(
    _ answers: [String: (Int, String)], recording requests: Requests = Requests()
  ) -> RhobearAccountClient {
    RhobearAccountClient { request in
      requests.all.withLock { $0.append(request) }
      let route = "\(request.httpMethod ?? "GET") \(request.url!.path(percentEncoded: true))"
      guard let (status, body) = answers[route] else { throw URLError(.notConnectedToInternet) }
      return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
  }

  // MARK: A signed-in computer's address

  @Test
  func everyRouteStaysUnderTheComputersRelayAddress() throws {
    let server = client([:]).server(studio, account)
    #expect(server.url == "https://api.rhobear.ai/v1/machines/m1/c")
    // The computer writes this key into its links: sha256 of opencode|https://api.rhobear.ai/v1/machines/m1/c.
    #expect(SessionDirectory.serverKey(for: server.persistenceID) == "cc4c42e01636")
    #expect(server.endpoint(path: "/api/info")?.absoluteString == "https://api.rhobear.ai/v1/machines/m1/c/api/info")
    #expect(
      server.endpoint(path: "/api/fs/read/a b.png", query: [URLQueryItem(name: "location[directory]", value: "/w")])?.path(percentEncoded: true)
        == "/v1/machines/m1/c/api/fs/read/a%20b.png"
    )
    var request = URLRequest(url: try #require(server.endpoint(path: "/api/info")))
    server.authorize(&request)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer session")
    #expect(ClientMcpProtocol.request(for: .init(server: server, directory: "/w", tools: []))?.url?.absoluteString.hasPrefix("wss://api.rhobear.ai/v1/machines/m1/c/api/") == true)
  }

  @Test
  func anyOtherSavedPathIsStillReplaced() {
    #expect(OpenCodeServer(url: "https://box.example/some/page", username: "", password: "").endpoint(path: "/api/info")?.absoluteString == "https://box.example/api/info")
    #expect(OpenCodeServer(url: "https://box.example/v1/machines/m1/c/more", username: "", password: "").relayPath == "")
    #expect(OpenCodeServer(url: "https://box.example/v1/machines/m1/c/", username: "", password: "").relayPath == "/v1/machines/m1/c")
  }

  @Test
  func anIdNeverClimbsOutOfItsPlace() {
    var odd = studio
    odd.id = "../a/b?c"
    #expect(client([:]).server(odd, account).url == "https://api.rhobear.ai/v1/machines/..%2Fa%2Fb%3Fc/c")
  }

  @Test
  func onlyASessionsServersCountAsSignedIn() {
    let signedIn = client([:]).server(studio, account)
    #expect(RhobearAccountClient.isSignedIn(signedIn))
    #expect(!RhobearAccountClient.isSignedIn(laptop))
    var typed = signedIn
    typed.headers = []
    #expect(!RhobearAccountClient.isSignedIn(typed))
  }

  // MARK: The cloud's contract

  @Test
  func theServersItBoughtAndThisPhonesKeyOnThem() async throws {
    let requests = Requests()
    let bought = client([
      "GET /v1/account/ssh-keys": (200, #"{"keys":[],"servers":[{"id":"s1","host":"192.0.2.7","user":"space","ssh":"open"},{"id":"s2","host":null}]}"#),
      "POST /v1/account/ssh-keys": (409, #"{"error":"ssh_key_exists"}"#),
    ], recording: requests)
    #expect(try await bought.servers(account) == [RhobearServer(id: "s1", host: "192.0.2.7", user: "space"), RhobearServer(id: "s2")])
    #expect(try await bought.letIn(account, publicKey: "ecdsa-sha2-nistp256 AAAA openrho-iphone") == [:])
    let taken = client(["POST /v1/account/ssh-keys": (201, #"{"id":"k1","servers":[{"id":"s1","keys":"on_server","ssh":"open"},{"id":"s2","keys":"offline"}]}"#)])
    #expect(try await taken.letIn(account, publicKey: "k") == ["s1": "on_server", "s2": "offline"])
    let sent = try #require(requests.all.withLock { $0.last?.httpBody })
    #expect((try JSONSerialization.jsonObject(with: sent) as? [String: String])?["publicKey"] == "ecdsa-sha2-nistp256 AAAA openrho-iphone")
    #expect(try await client(["GET /v1/account/ssh-keys": (200, #"{"keys":[]}"#)]).servers(account) == [], "a cloud that doesn't list them yet")
    let full = client(["POST /v1/account/ssh-keys": (409, #"{"error":"too_many_ssh_keys"}"#)])
    await #expect(throws: RhobearAccountError(code: "too_many_ssh_keys", status: 409)) { _ = try await full.letIn(account, publicKey: "k") }
  }

  @Test
  func theCallsCarryWhatTheCloudAsks() async throws {
    let requests = Requests()
    let client = client([
      "GET /v1/auth/rhobear/options": (200, #"{"enabled":true,"methods":["apple","google"]}"#),
      "POST /v1/auth/rhobear/start": (200, #"{"handoff":"h","secret":"s","url":"https://rhobear.ai/go"}"#),
      "POST /v1/auth/rhobear/finish": (200, #"{"accessToken":"session","email":"ada@example.com","signedInWith":"google"}"#),
      "GET /v1/machines": (200, #"{"machines":[{"id":"m1","name":"Studio","os":"darwin","online":true,"extra":1}]}"#),
      "POST /v1/auth/devices/sign-out": (200, #"{"ok":true}"#),
      "DELETE /v1/account": (202, #"{"erased":false}"#),
    ], recording: requests)
    #expect(try await client.options() == ["apple", "google"])
    #expect(try await client.start("google", email: nil) == .init(handoff: "h", secret: "s", url: URL(string: "https://rhobear.ai/go")))
    #expect(try await client.finish(handoff: "h", code: "c", secret: "s") == account)
    #expect(try await client.machines(account) == [studio])
    try await client.signOut(account)
    #expect(try await client.delete(account) == false)

    let sent = requests.all.withLock { $0 }
    func body(_ index: Int) -> NSDictionary? {
      sent[index].httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary }
    }
    #expect(body(1) == ["method": "google", "returnTo": "openrho"])
    #expect(body(2) == ["handoff": "h", "code": "c", "secret": "s"])
    #expect(body(5) == ["exportOptedOut": true])
    // The session goes only where it is needed, and never in an address.
    #expect(sent.map { $0.value(forHTTPHeaderField: "Authorization") } == [nil, nil, nil] + Array(repeating: "Bearer session", count: 3))
    #expect(sent.allSatisfy { $0.url?.absoluteString.contains("session") == false })
  }

  @Test
  func oneComputerSaysWhyItIsAway() async throws {
    let requests = Requests()
    func absence(_ machine: String) async throws -> ServerAbsence? {
      let client = client(["GET /v1/machines/m1": (200, "{\"machine\":\(machine)}")], recording: requests)
      return try await client.machine(client.server(studio, account)).absence
    }
    let seen = Date(timeIntervalSince1970: 1_798_005_600)
    let at = #""lastSeenAt":"2026-12-23T06:00:00.000Z""#
    #expect(try await absence(#"{"id":"m1","name":"S","online":false,"away":"closed",\#(at)}"#) == .init(reason: .closed, lastSeen: seen))
    #expect(try await absence(#"{"id":"m1","name":"S","online":false,"away":"switched_off",\#(at)}"#) == .init(reason: .switchedOff, lastSeen: seen))
    #expect(try await absence(#"{"id":"m1","name":"S","online":false,"away":"lost",\#(at)}"#) == .init(reason: .lost, lastSeen: seen))
    // An older OpenRho never says why, and a reason this app doesn't know is no reason.
    #expect(try await absence(#"{"id":"m1","name":"S","online":false,"away":null}"#) == .init(reason: .notConnected))
    #expect(try await absence(#"{"id":"m1","name":"S","online":false,"away":"moved"}"#) == .init(reason: .notConnected))
    #expect(try await absence(#"{"id":"m1","name":"S","online":true,"away":"closed",\#(at)}"#) == nil)
    #expect(requests.all.withLock { $0 }.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer session" })
    await #expect(throws: RhobearAccountError.malformed) { try await client([:]).machine(laptop) }
  }

  @Test
  func creditIsWhatTheCloudSaysAndNeverAGuess() async throws {
    let requests = Requests()
    let route = "GET /v1/inference/credit"
    #expect(try await client([route: (200, #"{"balanceUsd":4.209,"voice":{}}"#)], recording: requests).credit(account) == 4.209)
    #expect(requests.all.withLock { $0.first?.value(forHTTPHeaderField: "Authorization") } == "Bearer session")
    for odd in ["{}", #"{"balanceUsd":null}"#, #"{"balanceUsd":-1}"#] {
      await #expect(throws: RhobearAccountError.malformed) { try await client([route: (200, odd)]).credit(account) }
    }
    #expect(AccountFeature.Credit.left(4.209).text.contains("4.20"))
  }

  @Test
  func creditBelongsToTheAccountThatAsked() async {
    var signedIn = AccountFeature.State()
    signedIn.$account.withLock { $0 = account }
    let store = store(client(["GET /v1/inference/credit": (200, #"{"balanceUsd":4.2}"#)]), from: signedIn)
    await store.send(.creditRequested)
    await store.receive(\.creditLoaded) { $0.credit = .left(4.2) }
    var other = account
    other.token = "someone else"
    await store.send(.creditLoaded(other, .success(99)))
    // The old number doesn't stay.
    await store.send(.creditLoaded(account, .failure(RhobearAccountError(code: "network", status: 0)))) { $0.credit = .unread }
  }

  @Test
  func refusalsKeepTheCloudsReason() async {
    let refusing = client(["GET /v1/machines": (401, #"{"error":"unauthorized"}"#)])
    await #expect(throws: RhobearAccountError(code: "unauthorized", status: 401)) { try await refusing.machines(account) }
    await #expect(throws: RhobearAccountError(code: "network", status: 0)) { try await client([:]).machines(account) }
  }

  @Test
  func onlyTheSignInLinkIsACallback() throws {
    func callback(_ text: String) throws -> RhobearAccountClient.Callback? {
      RhobearAccountClient.callback(try #require(URL(string: text)))
    }
    #expect(try callback("openrho://auth/done?handoff=h&code=c") == .done(handoff: "h", code: "c"))
    #expect(try callback("openrho://auth/done?handoff=h&error=expired") == .failed(reason: "expired", handoff: "h"))
    #expect(try callback("openrho://auth/done") == .failed(reason: "not_finished", handoff: nil))
    #expect(try callback("openrho://pair?code=c") == nil)
    #expect(try callback("https://auth/done?handoff=h&code=c") == nil)
  }

  // MARK: The sign-in

  // A browser that answers at once has changed the stored sign-in before a test looks at the step before:
  // those tests check each step's own words and the end, not the state in between.

  private func store(
    _ client: RhobearAccountClient,
    from state: AccountFeature.State = AccountFeature.State(),
    browser: @escaping @Sendable (URL) async -> WebSignInClient.Outcome = { _ in .cancelled }
  ) -> TestStoreOf<AccountFeature> {
    TestStore(initialState: state) { AccountFeature() } withDependencies: {
      $0.rhobearAccount = client
      $0.webSignIn.open = browser
    }
  }

  private let start = (200, #"{"handoff":"h","secret":"s","url":"https://rhobear.ai/go"}"#)
  private let finished = (200, #"{"accessToken":"session","email":"ada@example.com","signedInWith":"google"}"#)
  private let list = (200, #"{"machines":[{"id":"m1","name":"Studio","os":"darwin","online":true}]}"#)

  @Test
  func aSignInComesBackWithTheAccountsServers() async {
    let back = URL(string: "openrho://auth/done?handoff=h&code=c")!
    let store = store(client([
      "POST /v1/auth/rhobear/start": start, "POST /v1/auth/rhobear/finish": finished, "GET /v1/machines": list,
    ])) { url in
      url.absoluteString == "https://rhobear.ai/go" ? .returned(back) : .failed
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.signInTapped(method: "google", email: nil)) { $0.isWorking = true }
    await store.receive(\.signInStarted)
    await store.receive(\.browserClosed) { $0.isPresented = true }
    await store.receive(\.signInFinished) {
      $0.$pending.withLock { $0 = nil }
      $0.isWorking = false
      $0.isLoadingMachines = true
      $0.$account.withLock { $0 = self.account }
    }
    await store.receive(\.machinesLoaded) {
      $0.isLoadingMachines = false
      $0.machines = [self.studio]
    }
  }

  /// iOS may close the app while the person looks for the emailed link: the link still signs this phone in.
  @Test
  func anEmailedLinkSignsInAfterTheAppWasClosed() async {
    let answers = [
      "POST /v1/auth/rhobear/start": (200, #"{"handoff":"h","secret":"s"}"#),
      "POST /v1/auth/rhobear/finish": finished, "GET /v1/machines": list,
    ]
    let before = store(client(answers))
    await before.send(.signInTapped(method: "email", email: "ada@example.com")) { $0.isWorking = true }
    await before.receive(\.signInStarted) {
      $0.$pending.withLock { $0 = .init(handoff: "h", secret: "s") }
      $0.isWorking = false
      $0.emailSentTo = "ada@example.com"
    }

    @Dependency(\.keychainStorage) var keychain
    #expect(keychain.data(for: "rhobear-pending-sign-in") != nil)

    // Started again: nothing but what was saved is left.
    let after = store(client(answers), from: AccountFeature.State())
    #expect(after.state.emailSentTo == nil)
    after.exhaustivity = .off(showSkippedAssertions: false)
    await after.send(.linkOpened(URL(string: "openrho://auth/done?handoff=h&code=c")!))
    await after.receive(\.signInFinished)
    await after.receive(\.machinesLoaded)
    #expect(after.state.account == account)
    #expect(after.state.pending == nil)
  }

  // Each way a sign-in fails leaves the buttons working, waits for nothing, and says why.

  @Test
  func aRefusedStartSaysSoAndCanBeTriedAgain() async {
    let store = store(client([:]))
    await store.send(.signInTapped(method: "google", email: nil)) { $0.isWorking = true }
    await store.receive(\.signInStarted) {
      $0.isWorking = false
      $0.error = "Couldn’t reach RHOBEAR. Check your connection and try again."
    }
    #expect(store.state.pending == nil)
  }

  @Test
  func aSignInPageThatDidNotOpenSaysSoAndCanBeTriedAgain() async {
    let store = store(client(["POST /v1/auth/rhobear/start": start]), browser: { _ in .failed })
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.signInTapped(method: "google", email: nil)) { $0.isWorking = true }
    await store.receive(\.signInStarted)
    await store.receive(\.browserClosed) {
      $0.$pending.withLock { $0 = nil }
      $0.isWorking = false
      $0.error = "Couldn’t open the sign-in page. Try again."
    }
  }

  @Test
  func thisPhonesOwnExpiredSignInSaysSoAndCanBeTriedAgain() async {
    let back = URL(string: "openrho://auth/done?handoff=h&error=expired")!
    let store = store(client(["POST /v1/auth/rhobear/start": start]), browser: { _ in .returned(back) })
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.signInTapped(method: "google", email: nil)) { $0.isWorking = true }
    await store.receive(\.signInStarted)
    await store.receive(\.browserClosed) {
      $0.isPresented = true
      $0.$pending.withLock { $0 = nil }
      $0.isWorking = false
      $0.error = "That sign-in took too long and expired. Try again."
    }
  }

  @Test
  func aRefusedFinishSaysSoAndCanBeTriedAgain() async {
    let back = URL(string: "openrho://auth/done?handoff=h&code=c")!
    let store = store(client([
      "POST /v1/auth/rhobear/start": start, "POST /v1/auth/rhobear/finish": (410, #"{"error":"sign_in_expired"}"#),
    ]), browser: { _ in .returned(back) })
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.signInTapped(method: "google", email: nil)) { $0.isWorking = true }
    await store.receive(\.signInStarted)
    await store.receive(\.browserClosed) { $0.isPresented = true }
    await store.receive(\.signInFinished) {
      $0.$pending.withLock { $0 = nil }
      $0.isWorking = false
      $0.error = "That sign-in took too long and expired. Try again."
    }
    #expect(store.state.account == nil)
  }

  @Test
  func closingTheSignInPageIsNotAnError() async {
    let store = store(client(["POST /v1/auth/rhobear/start": start]))
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.signInTapped(method: "apple", email: nil)) { $0.isWorking = true }
    await store.receive(\.signInStarted)
    await store.receive(\.browserClosed) {
      $0.$pending.withLock { $0 = nil }
      $0.isWorking = false
    }
  }

  @Test
  func aStrayFailureLinkChangesNothingAndAnotherPhonesLinkCannotFinish() async {
    var waiting = AccountFeature.State()
    waiting.$pending.withLock { $0 = .init(handoff: "h", secret: "s") }
    waiting.methods = ["google"]
    let store = store(client([:]), from: waiting)
    await store.send(.linkOpened(URL(string: "openrho://auth/done?handoff=other&error=expired")!))
    await store.send(.linkOpened(URL(string: "openrho://auth/done?handoff=other&code=c")!)) {
      $0.isPresented = true
      $0.error = "That sign-in link was started on another phone or an earlier try. Start again here."
    }
  }

  @Test
  func aRefusedDeletionKeepsTheAccountAndAnEndedSessionForgetsIt() async {
    var signedIn = AccountFeature.State()
    signedIn.methods = ["google"]
    signedIn.$account.withLock { $0 = account }
    let refused = store(client([
      "DELETE /v1/account": (403, #"{"error":"account_deletion_needs_a_sign_in_within_5_minutes"}"#),
      "GET /v1/machines": (401, #"{"error":"unauthorized"}"#),
    ]), from: signedIn)
    await refused.send(.deleteConfirmed) { $0.isDeleting = true }
    await refused.receive(\.deleted) {
      $0.isDeleting = false
      $0.error = "To delete your account, sign out, sign in again, then delete within 5 minutes. This makes sure it’s you."
    }
    await refused.send(.refreshed) {
      $0.error = nil
      $0.isLoadingMachines = true
    }
    await refused.receive(\.machinesLoaded) {
      $0.isLoadingMachines = false
      $0.error = "Your RHOBEAR sign-in ended. Sign in again to see your servers."
      $0.$account.withLock { $0 = nil }
    }
    await refused.receive(\.delegate.signedOut)
  }

  // MARK: The app's servers

  @Test
  func signingOutForgetsTheSessionsServersAndLeavesTheirHome() async {
    let signedIn = client([:]).server(studio, account)
    var state = AppFeature.State()
    state.account.methods = ["google"]
    state.account.$account.withLock { $0 = account }
    state.connection = .connected
    state.home = HomeFeature.State(server: signedIn, snapshot: .init(projects: [], sessions: [], activeSessionIDs: []))
    state.$savedServer.withLock { $0 = signedIn }
    state.$savedServers.withLock { $0 = [signedIn, laptop] }
    let answer = AsyncStream<Void>.makeStream()
    let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
      $0.rhobearAccount = RhobearAccountClient { request in
        for await _ in answer.stream { break }
        return (Data(#"{"ok":true}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      }
    }
    store.exhaustivity = .off
    await store.send(.account(.signOutTapped))
    #expect(store.state.account.isSigningOut)
    #expect(store.state.account.account == account, "not before the cloud says so")
    answer.continuation.yield()
    await store.receive(\.serverDeleted)
    #expect(!store.state.account.isSigningOut)
    #expect(store.state.account.account == nil)
    #expect(store.state.home == nil)
    #expect(store.state.savedServer == nil)
    #expect(store.state.savedServers == [laptop])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(arguments: [(503, #"{"error":"unavailable"}"#, true), (200, "{}", true), (0, "", true), (401, #"{"error":"unauthorized"}"#, false)])
  func aSignOutTheCloudDidNotConfirmStaysSignedIn(status: Int, body: String, staysSignedIn: Bool) async {
    var state = AccountFeature.State()
    state.methods = ["google"]
    state.$account.withLock { $0 = account }
    let store = TestStore(initialState: state) { AccountFeature() } withDependencies: {
      $0.rhobearAccount = client(status == 0 ? [:] : ["POST /v1/auth/devices/sign-out": (status, body)])
    }
    store.exhaustivity = .off
    await store.send(.signOutTapped)
    await store.receive(\.signOutAnswered)
    #expect((store.state.account == account) == staysSignedIn)
    #expect((store.state.error != nil) == staysSignedIn)
    #expect(!store.state.isSigningOut)
    await store.skipInFlightEffects(strict: false)
  }

  @Test
  func anAnswerAboutAnEarlierAccountLeavesTheNewOneAlone() async {
    let earlier = RhobearAccount(token: "earlier", email: nil, signedInWith: nil)
    var state = AccountFeature.State()
    state.$pending.withLock { $0 = .init(handoff: "h", secret: "s") }
    state.isSigningOut = true
    state.isDeleting = true
    state.$account.withLock { $0 = earlier }
    let store = TestStore(initialState: state) { AccountFeature() } withDependencies: { $0.rhobearAccount = client([:]) }
    store.exhaustivity = .off
    await store.send(.signInFinished(handoff: "h", .success(account)))
    #expect(!store.state.isSigningOut && !store.state.isDeleting)
    await store.send(.signOutAnswered(earlier, nil))
    #expect(store.state.account == account)
    await store.skipInFlightEffects(strict: false)
  }

  @Test
  func aComputerPickedOnTheFirstScreenConnectsThroughTheRelay() async {
    var state = AppFeature.State()
    state.account.isPresented = true
    state.account.$account.withLock { $0 = account }
    let asked = Mutex<[String]>([])
    let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
      $0.openCodeClient.health = { server in asked.withLock { $0.append(server.endpoint(path: "/api/info")?.absoluteString ?? "") } }
      $0.openCodeClient.homeSnapshot = { _ in .init(projects: [], sessions: [], activeSessionIDs: []) }
    }
    store.exhaustivity = .off
    await store.send(.account(.machineTapped(studio)))
    await store.receive(\.account.delegate.connect)
    #expect(!store.state.account.isPresented)
    await store.receive(\.homeResponse)
    #expect(asked.withLock { $0 }.allSatisfy { $0 == "https://api.rhobear.ai/v1/machines/m1/c/api/info" })
    #expect(store.state.home?.server.friendlyName == "Studio")
    await store.skipInFlightEffects(strict: false)
  }

  // MARK: A link to one chat

  private func chatLink(on machine: String = "m1") -> SystemAction {
    let key = SessionDirectory.serverKey(for: client([:]).server(RhobearMachine(id: machine, name: "", online: true), account).persistenceID)
    return SystemAction(serverKey: key, destination: .session("ses_linked"))
  }

  private func linkStore(_ state: AppFeature.State, _ answers: [String: (Int, String)]) -> TestStoreOf<AppFeature> {
    let cloud = client(answers)
    let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
      $0.rhobearAccount = cloud
      $0.openCodeClient.health = { _ in }
      $0.openCodeClient.homeSnapshot = { _ in
        .init(projects: [], sessions: [.init(id: "ses_linked", title: "Linked", projectID: "p", directory: "/w", updatedAt: .init(timeIntervalSince1970: 1))], activeSessionIDs: [])
      }
      $0.openCodeClient.transcript = { _, _, _ in try? await Task.sleep(for: .seconds(3600)); return [] }
    }
    store.exhaustivity = .off
    return store
  }

  private let studioListed = ["GET /v1/machines": (200, #"{"machines":[{"id":"m2","name":"Laptop","online":true},{"id":"m1","name":"Studio","online":true}]}"#)]

  @Test
  func aLinkOpensItsChatOnAComputerOnlyTheAccountKnows() async {
    var state = AppFeature.State()
    state.account.$account.withLock { $0 = account }
    let store = linkStore(state, studioListed)
    await store.send(.systemActionReceived(chatLink()))
    #expect(store.state.systemActionError == nil)
    await store.receive(\.homeResponse)
    #expect(store.state.home?.server.friendlyName == "Studio")
    await store.receive(\.home.systemActionOpened)
    await store.receive(.home(.sessionTapped("ses_linked")))
    #expect(store.state.chatLink == nil && store.state.pendingSystemAction == nil)
    await store.skipInFlightEffects(strict: false)
  }

  @Test
  func aLinkWaitsForTheSignIn() async {
    let store = linkStore(AppFeature.State(), studioListed)
    await store.send(.systemActionReceived(chatLink()))
    await store.receive(\.account.opened)
    #expect(store.state.account.isPresented && store.state.chatLink == chatLink())
    store.state.account.$account.withLock { $0 = account }
    await store.send(.account(.refreshed))
    await store.receive(.home(.sessionTapped("ses_linked")))
    #expect(!store.state.account.isPresented && store.state.home?.server.friendlyName == "Studio")
    await store.skipInFlightEffects(strict: false)
  }

  @Test
  func aClosedSignInForgetsTheLink() async {
    let closed = linkStore(AppFeature.State(), studioListed)
    await closed.send(.systemActionReceived(chatLink()))
    await closed.receive(\.account.opened)
    await closed.send(.account(.dismissed))
    #expect(closed.state.chatLink == nil)
    await closed.skipInFlightEffects(strict: false)
  }

  @Test
  func aLinkToAnotherAccountsComputerSaysSo() async {
    var state = AppFeature.State()
    state.account.$account.withLock { $0 = account }
    let store = linkStore(state, studioListed)
    await store.send(.systemActionReceived(chatLink(on: "someone-elses")))
    await store.receive(\.account.machinesLoaded)
    #expect(store.state.systemActionError == computerNotInAccountMessage)
    #expect(store.state.chatLink == nil && store.state.connectionAttempt == nil)
    await store.skipInFlightEffects(strict: false)
  }

  @Test
  func theScannerTakesAChatsLinkAndNoOtherOne() async throws {
    let key = try #require(chatLink().serverKey)
    let text = "openrho://session/ses_linked?server=\(key)"
    #expect(SystemAction(chatLink: " \(text)\n") == chatLink())
    #expect(SystemAction(chatLink: "openrho://session/ses_linked") == nil)
    #expect(SystemAction(chatLink: "openrho://new-session?server=\(key)") == nil)
    var state = AppFeature.State()
    state.isScanningPairingCode = true
    state.account.$account.withLock { $0 = account }
    let store = linkStore(state, studioListed)
    await store.send(.pairingCodeScanned(text))
    #expect(!store.state.isScanningPairingCode && store.state.errorMessage == nil)
    await store.receive(.systemActionReceived(chatLink()))
    await store.receive(.home(.sessionTapped("ses_linked")))
    await store.skipInFlightEffects(strict: false)
  }

  // MARK: What to try when nothing answers

  @Test
  func theFailurePageSaysWhatToTryOnlyWhenNothingAnswered() {
    func message(_ error: OpenCodeClientError) -> String? {
      var state = AppFeature.State()
      let detail = ConnectionFailureDetail(url: URL(string: "http://192.168.1.20:4096")!, error: error)
      state.connection = .failed(message: "Down.", context: .init(server: laptop, phase: .connect, attempt: 1, details: [detail]))
      state.diagnosis = ConnectionDoctorClient.testValue.instantDiagnose(
        .init(phase: "Connect", candidateURLs: [laptop.url], errorMessage: "Down.", priorDetails: [detail])
      )
      return state.resonanceScreen.failureMessage
    }
    #expect(message(.init(message: "Down.", urlErrorCode: URLError.timedOut.rawValue))
      == "Down.\nCheck that your computer is on with OpenRho open, and that this device is on the same network.")
    #expect(message(.init(message: "Down.", statusCode: 500)) == "Down.")
  }
}
