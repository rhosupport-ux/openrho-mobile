import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// The first start, Look Around and You: a way on and back from every page,
/// answers kept and told once, and nobody landing in pairing.
@MainActor
struct StartFeatureTests {
  private let server = OpenCodeServer(url: "http://10.0.0.5:4096", username: "opencode", password: "p")

  private func store(_ change: (inout StartFeature.State) -> Void = { _ in }) -> TestStoreOf<StartFeature> {
    var state = StartFeature.State()
    change(&state)
    return TestStore(initialState: state) { StartFeature() }
  }

  @Test
  func everySceneHasAWayOnAndAWayBack() async {
    let store = store()
    await store.send(.go(.show)) { $0.page = .show }
    for scene in StartFeature.Scene.allCases.dropFirst() { await store.send(.next) { $0.scene = scene } }
    await store.send(.next) { $0.page = .choose }
    await store.send(.back) {
      $0.page = .show
      $0.scene = .server
    }
    for scene in StartFeature.Scene.allCases.dropLast().reversed() { await store.send(.back) { $0.scene = scene } }
    await store.send(.back) { $0.page = .open }
  }

  @Test
  func theOneAnswerIsKeptAndNobodyHasHeardItYet() async {
    let store = store()
    await store.send(.jobPicked("teacher")) { $0.$answers.withLock { $0.job = "teacher" } }
    #expect(store.state.answers.role == "educator")
    await store.send(.handTapped("Gmail")) { $0.$answers.withLock { $0.hands = ["Gmail"] } }
    await store.send(.handTapped("Imagine")) { $0.$answers.withLock { $0.hands = ["Gmail", "Imagine"] } }
    await store.send(.handTapped("Gmail")) { $0.$answers.withLock { $0.hands = ["Imagine"] } }
    let heard = store.state.answers
    await store.send(.told("one", heard)) { $0.$answers.withLock { $0.told = ["one"] } }
    // Said again under You: it replaces what the computers have, and they hear it again.
    await store.send(.aboutTapped(true)) { $0.isAboutOpen = true }
    await store.send(.jobPicked("maker")) {
      $0.$answers.withLock {
        $0.job = "maker"
        $0.replaces = true
        $0.told = []
      }
    }
    // An answer to the earlier words says nothing about the new ones.
    await store.send(.told("one", heard))
  }

  @Test
  func lookingAroundIsRememberedAndConnectingLeadsBackToIt() async {
    let store = store { $0.page = .choose }
    await store.send(.lookAroundTapped) {
      $0.$answers.withLock { $0.lookedAround = true }
      $0.isLookingAround = true
      $0.tab = .look
    }
    #expect(StartFeature.State().isLookingAround, "The tabs show at the next launch too")
    await store.send(.go(.connect)) {
      $0.page = .connect
      $0.isLookingAround = false
    }
    await store.send(.go(.link)) { $0.page = .link }
    await store.send(.back) { $0.page = .connect }
    await store.send(.back) { $0.isLookingAround = true }
  }

  @Test
  func askingForSomethingOpensTheChat() async {
    let store = store {
      $0.tab = .look
      $0.openCard = "gmail"
    }
    await store.send(.asked(.ask("Help me set up Gmail in OpenRho."))) {
      $0.tab = .chat
      $0.openCard = nil
    }
  }

  // MARK: The catalog

  @Test
  func theSamplesFitTheJobUntilAnotherIsAskedFor() throws {
    let catalog = try #require(StartCatalog.bundled)
    #expect(catalog.jobs.count == 8)
    var state = StartFeature.State()
    for job in catalog.jobs {
      state.$answers.withLock { $0.job = job.id }
      for tool in ["imagine", "search", "voice", "vision", "3d"] {
        #expect(catalog.samples(of: tool).indices.contains(state.sampleIndex(tool, in: catalog)), "\(job.id) \(tool)")
      }
    }
    state.samples["voice"] = 1
    #expect(state.sampleIndex("voice", in: catalog) == 1)
    state.samples["voice"] = 99
    #expect(state.sampleIndex("voice", in: catalog) == catalog.samples(of: "voice").count - 1)
  }

  @Test
  func everyPictureAndVoiceTheCatalogNamesIsInTheApp() throws {
    let catalog = try #require(StartCatalog.bundled)
    var named = Array(catalog.icons.values) + catalog.jobs.map(\.icon)
    for card in catalog.cards { named += [card.photo, card.icon, card.badge].compactMap { $0 } }
    for sample in catalog.samples.values.joined() { named += sample.files }
    #expect(named.filter { StartCatalog.url($0) == nil } == [])
  }

  @Test
  func nothingInTheCatalogNamesAPriceOrAShop() throws {
    let catalog = try #require(StartCatalog.bundled)
    let words = catalog.cards.map { "\($0.name) \($0.line) \($0.note)" }.joined(separator: "\n")
    #expect(!words.contains(/(?i)[$€£]\s?\d|per month|\/mo\b|coming soon|\bbuy\b/))
  }

  @Test
  func theCatalogFindsByNameAndByLine() throws {
    let catalog = try #require(StartCatalog.bundled)
    #expect(catalog.cards(of: nil, matching: "  VOICE ").contains { $0.name == "Voice" })
    #expect(catalog.cards(of: .models, matching: "").allSatisfy { $0.kind == .models })
    #expect(!catalog.cards(of: nil, matching: "").isEmpty)
    #expect(catalog.cards(of: nil, matching: "zzzz").isEmpty)
  }

  // MARK: The computer's About you

  private func about(role: String? = nil, view: String? = nil, remember: Bool? = nil) -> AboutYou {
    AboutYou(account: "a", profile: .init(role: role, view: view, answers: .init(openrho: .init(remember: remember)), revision: "7"))
  }

  @Test
  func anAnswerAlreadyOnTheComputerStaysUnlessChangedOnPurpose() {
    var answers = StartAnswers(job: "business", view: "results")
    #expect(about(role: "developer").change(for: answers)?.fields == .init(role: nil, view: "results", answers: .init()))
    #expect(about(role: "developer", view: "builder").change(for: answers) == nil)
    answers.replaces = true
    #expect(about(role: "developer", view: "results", remember: true).change(for: answers)?.fields == .init(role: "business_owner", view: nil, answers: nil))
  }

  @Test
  func aNoToRememberingStaysANo() {
    let answers = StartAnswers(job: "maker")
    #expect(about(remember: false).change(for: answers)?.fields.answers == nil)
    #expect(about().change(for: answers)?.fields.answers == .init())
  }

  @Test
  func aComputerWithoutAProfileGetsItsFirst() throws {
    let empty = try JSONDecoder().decode(AboutYou.self, from: Data(#"{"account":null,"profile":null}"#.utf8))
    let change = try #require(empty.change(for: StartAnswers(job: "student")))
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(change)) as? NSDictionary
    #expect(json == ["account": NSNull(), "revision": NSNull(), "fields": ["role": "student", "answers": ["remember": true]]])
  }

  // MARK: The app around it

  @Test
  func aModelReadyOnTheIPhoneIsNoComputerUntilThePersonChatsWithIt() {
    @Shared(.savedServers) var servers
    @Shared(.savedServer) var current
    $servers.withLock { $0 = [.thisPhone] }
    $current.withLock { $0 = nil }
    var state = AppFeature.State()
    state.start.isLookingAround = true
    #expect(state.looksAround, "the page of models stays open over the tabs")
    state.connection = .loadingHome(.thisPhone)
    #expect(!state.showsResonance, "nothing is paired on the way in")
    state.connection = .idle
    $current.withLock { $0 = .thisPhone }
    #expect(!state.showsResonance)
  }

  @Test
  func theOpeningLeadsToTheScenesAndNotToPairing() async {
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() }
    #expect(store.state.showsResonance)
    #expect(!store.state.showsStart, "The opening itself")
    await store.send(.start(.go(.show))) { $0.start.page = .show }
    #expect(store.state.showsStart)
    await store.send(.start(.lookAroundTapped)) {
      $0.start.$answers.withLock { $0.lookedAround = true }
      $0.start.isLookingAround = true
      $0.start.tab = .look
    }
    #expect(store.state.looksAround)
    // With no computer, a card's button and My Servers both lead to connecting one.
    await store.send(.start(.asked(.computers)))
    await store.receive(\.start.go) {
      $0.start.page = .connect
      $0.start.isLookingAround = false
    }
    #expect(store.state.showsStart)
  }

  @Test
  func youLeadsToSettingsOnceAComputerIsThere() async {
    var state = AppFeature.State()
    let without = TestStore(initialState: state) { AppFeature() }
    await without.send(.start(.asked(.settings)))
    state.home = HomeFeature.State(server: server, snapshot: OpenCodeHomeSnapshot(projects: [], sessions: [], activeSessionIDs: []))
    state.start.tab = .you
    let store = TestStore(initialState: state) { AppFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.start(.asked(.settings)))
    await store.receive(\.home.settingsTapped)
    #expect(store.state.home?.isSettingsShown == true)
  }

  @Test
  func theOpenComputerHearsTheAnswerOnce() async {
    let told = LockIsolated<[StartAnswers]>([])
    var state = AppFeature.State()
    state.home = HomeFeature.State(server: server, snapshot: OpenCodeHomeSnapshot(projects: [], sessions: [], activeSessionIDs: []))
    state.start.tab = .you
    let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
      $0.openCodeClient.tellAboutYou = { _, answers throws(OpenCodeClientError) in told.withValue { $0.append(answers) } }
    }
    await store.send(.start(.viewPicked("results"))) { $0.start.$answers.withLock { $0.view = "results" } }
    await store.receive(\.start.told) { [server] in $0.start.$answers.withLock { $0.told = [server.persistenceID] } }
    #expect(told.value.map(\.view) == ["results"])
    await store.send(.start(.tabPicked(.look))) { $0.start.tab = .look }
    #expect(told.value.count == 1)
  }

  @Test
  func anOlderComputerThatCannotBeToldIsAskedAgainLater() async {
    var state = AppFeature.State()
    state.home = HomeFeature.State(server: server, snapshot: OpenCodeHomeSnapshot(projects: [], sessions: [], activeSessionIDs: []))
    let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
      $0.openCodeClient.tellAboutYou = { _, _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "404") }
    }
    await store.send(.start(.jobPicked("student"))) { $0.start.$answers.withLock { $0.job = "student" } }
    await store.finish()
    #expect(store.state.startNews != nil)
  }

  @Test
  func signingInOnTheStartsPageLeadsToTheComputersWithoutTheSheet() async {
    let account = RhobearAccount(token: "t", email: "kit@example.com", signedInWith: "apple")
    var state = AppFeature.State()
    state.start.page = .signIn
    state.account.$pending.withLock { $0 = .init(handoff: "h", secret: "s") }
    let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
      $0.rhobearAccount = RhobearAccountClient { request in
        (Data(#"{"machines":[]}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      }
    }
    store.exhaustivity = .off
    await store.send(.account(.signInFinished(handoff: "h", .success(account))))
    await store.receive(\.start.go) { $0.start.page = .connect }
    #expect(!store.state.account.isPresented)
    await store.skipInFlightEffects(strict: false)
  }

  // MARK: The first session

  @Test
  func aComputerWithNothingToThinkWithSaysTheOneThingLeft() async {
    var state = SessionFeature.State(server: server, draftProject: nil, projects: [])
    state.starterPrompts = SessionFeature.State.firstSessionStarters()
    let store = TestStore(initialState: state) { SessionFeature() }
    store.exhaustivity = .off
    await store.send(.modelsResponse(.success(OpenCodeModelCatalog(models: [])))) { $0.lacksModels = true }
  }

  @Test
  func whatWasTickedIsOfferedAfterTheFirstJob() {
    let starters = SessionFeature.State.firstSessionStarters(hands: ["Imagine", "Gmail", "Drive", "GitHub"])
    #expect(starters.count == 4)
    #expect(starters[0] == "Look through my Downloads and tell me what can go. Change nothing yet.")
    #expect(starters[3] == "Help me set up Drive in OpenRho.")
  }
}
