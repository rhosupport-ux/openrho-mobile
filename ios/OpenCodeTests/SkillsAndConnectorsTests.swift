import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Settings › Skills and Settings › Connectors: the list, a switch on each
/// row, the state in words, and one way on when it fails.
@MainActor
@Suite("Skills and Connectors")
struct SkillsAndConnectorsTests {
  private let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "opencode", password: "secret")
  private let away = OpenCodeServer(url: "https://relay.example/v1/machines/m1/c", username: "opencode", password: "secret")

  private func skill(id: String = "review", on: Bool? = false) -> OpenCodeAutocompleteSkill {
    OpenCodeAutocompleteSkill(id: id, name: id, description: "Reviews a change", on: on)
  }

  private func skillsState(
    _ skills: [OpenCodeAutocompleteSkill],
    server: OpenCodeServer? = nil
  ) -> ServerCapabilitiesFeature.State {
    var state = ServerCapabilitiesFeature.State(server: server ?? self.server, page: .skills)
    state.capabilities = OpenCodeServerCapabilities(location: nil, mcpServers: [], skills: skills, accounts: [])
    return state
  }

  private func connectorState(
    _ servers: [OpenCodeMCPServer],
    server: OpenCodeServer? = nil
  ) -> ServerCapabilitiesFeature.State {
    var state = ServerCapabilitiesFeature.State(server: server ?? self.server, page: .connectors)
    state.capabilities = OpenCodeServerCapabilities(location: nil, mcpServers: servers, skills: [], accounts: [])
    return state
  }

  @Test func switchOnAndOff() async {
    let calls = LockIsolated<[String]>([])
    let store = TestStore(initialState: skillsState([skill(on: false)])) {
      ServerCapabilitiesFeature()
    } withDependencies: {
      $0.openCodeClient.setSkillEnabled = { _, id, on in
        calls.withValue { $0.append("\(id):\(on)") }
      }
    }
    await store.send(.skillToggled(id: "review", on: true)) {
      $0.changingSkills = ["review"]
      $0.wishedSkills = ["review": true]
    }
    await store.receive(\.skillChanged) {
      $0.changingSkills = []
      $0.wishedSkills = [:]
      if var capabilities = $0.capabilities {
        capabilities.skills[0].on = true
        $0.capabilities = capabilities
      }
    }
    await store.send(.skillToggled(id: "review", on: false)) {
      $0.changingSkills = ["review"]
      $0.wishedSkills = ["review": false]
    }
    await store.receive(\.skillChanged) {
      $0.changingSkills = []
      $0.wishedSkills = [:]
      if var capabilities = $0.capabilities {
        capabilities.skills[0].on = false
        $0.capabilities = capabilities
      }
    }
    #expect(calls.value == ["review:true", "review:false"])
  }

  @Test func connectorSwitchOnAndOff() async {
    let calls = LockIsolated<[String]>([])
    let connected = LockIsolated(false)
    let store = TestStore(initialState: connectorState([
      OpenCodeMCPServer(name: "github", status: .disabled),
    ])) {
      ServerCapabilitiesFeature()
    } withDependencies: {
      $0.openCodeClient.setMCPConnected = { _, name, on in
        calls.withValue { $0.append("\(name):\(on)") }
        connected.setValue(on)
      }
      $0.openCodeClient.mcpServers = { _ in
        [OpenCodeMCPServer(name: "github", status: connected.value ? .connected : .disabled)]
      }
    }
    await store.send(.connectorToggled(name: "github", on: true)) {
      $0.changingMCP = ["github"]
      $0.wishedMCP = ["github": true]
      $0.sentMCP = ["github": true]
    }
    #expect(store.state.mcpServers.first?.status == .pending)
    await store.receive(\.mcpChanged) {
      $0.changingMCP = []
      $0.wishedMCP = [:]
      $0.sentMCP = [:]
      $0.isLoading = true
    }
    await store.receive(\.loaded) {
      $0.isLoading = false
      $0.capabilities = OpenCodeServerCapabilities(
        location: nil,
        mcpServers: [OpenCodeMCPServer(name: "github", status: .connected)],
        skills: [],
        accounts: []
      )
    }
    await store.send(.connectorToggled(name: "github", on: false)) {
      $0.changingMCP = ["github"]
      $0.wishedMCP = ["github": false]
      $0.sentMCP = ["github": false]
    }
    #expect(store.state.mcpServers.first?.status == .disabled)
    await store.receive(\.mcpChanged) {
      $0.changingMCP = []
      $0.wishedMCP = [:]
      $0.sentMCP = [:]
      $0.isLoading = true
    }
    await store.receive(\.loaded) {
      $0.isLoading = false
      $0.capabilities = OpenCodeServerCapabilities(
        location: nil,
        mcpServers: [OpenCodeMCPServer(name: "github", status: .disabled)],
        skills: [],
        accounts: []
      )
    }
    #expect(calls.value == ["github:true", "github:false"])
  }

  @Test func failurePutsItBack() async {
    let store = TestStore(initialState: skillsState([skill(on: false)])) {
      ServerCapabilitiesFeature()
    } withDependencies: {
      $0.openCodeClient.setSkillEnabled = { _, _, _ throws(OpenCodeClientError) in
        throw OpenCodeClientError(message: "Nope")
      }
    }
    await store.send(.skillToggled(id: "review", on: true)) {
      $0.changingSkills = ["review"]
      $0.wishedSkills = ["review": true]
    }
    await store.receive(\.skillChangeFailed) {
      $0.changingSkills = []
      $0.wishedSkills = [:]
      $0.skillError = "Couldn’t turn review on"
    }
    #expect(store.state.skills.first?.on == false)
    #expect(store.state.skillIsOn(store.state.skills[0]) == false)
  }

  @Test func twoPresses() async {
    let gate = AsyncStream<Void>.makeStream()
    let calls = LockIsolated<[String]>([])
    let store = TestStore(initialState: skillsState([skill(on: false)])) {
      ServerCapabilitiesFeature()
    } withDependencies: {
      $0.openCodeClient.setSkillEnabled = { _, id, on in
        calls.withValue { $0.append("\(id):\(on)") }
        if calls.value.count == 1 {
          for await _ in gate.stream { break }
        }
      }
    }
    await store.send(.skillToggled(id: "review", on: true)) {
      $0.changingSkills = ["review"]
      $0.wishedSkills = ["review": true]
    }
    for _ in 0..<200 where calls.value.isEmpty {
      try? await Task.sleep(for: .milliseconds(5))
    }
    await store.send(.skillToggled(id: "review", on: false)) {
      $0.wishedSkills = ["review": false]
    }
    #expect(calls.value == ["review:true"])
    gate.continuation.finish()
    await store.receive(\.skillChanged) {
      $0.wishedSkills = ["review": false]
      if var capabilities = $0.capabilities {
        capabilities.skills[0].on = true
        $0.capabilities = capabilities
      }
    }
    await store.receive(\.skillChanged) {
      $0.changingSkills = []
      $0.wishedSkills = [:]
      if var capabilities = $0.capabilities {
        capabilities.skills[0].on = false
        $0.capabilities = capabilities
      }
    }
    #expect(calls.value == ["review:true", "review:false"])
  }

  @Test func goneSkill() async {
    let empty = OpenCodeServerCapabilities(location: nil, mcpServers: [], skills: [], accounts: [])
    let store = TestStore(initialState: skillsState([skill(on: false)])) {
      ServerCapabilitiesFeature()
    } withDependencies: {
      $0.openCodeClient.setSkillEnabled = { _, _, _ throws(OpenCodeClientError) in
        throw OpenCodeClientError(message: "Gone", statusCode: 404)
      }
      $0.openCodeClient.skills = { _, _ in [] }
    }
    await store.send(.skillToggled(id: "review", on: true)) {
      $0.changingSkills = ["review"]
      $0.wishedSkills = ["review": true]
    }
    await store.receive(\.skillChangeFailed) {
      $0.changingSkills = []
      $0.wishedSkills = [:]
      $0.skillError = "This skill is gone"
      $0.isLoading = true
    }
    await store.receive(\.loaded) {
      $0.isLoading = false
      $0.capabilities = empty
    }
    #expect(store.state.skills.isEmpty)
  }

  @Test func notLetInThenLetInLoads() async {
    let letIn = LockIsolated(false)
    let store = TestStore(initialState: ServerCapabilitiesFeature.State(server: server, page: .skills)) {
      ServerCapabilitiesFeature()
    } withDependencies: {
      $0.openCodeClient.skills = { _, _ throws(OpenCodeClientError) in
        guard letIn.value else {
          throw OpenCodeClientError(message: "Not yet", refusal: "phone_not_let_in")
        }
        return [OpenCodeAutocompleteSkill(id: "review", name: "review", description: "Reviews a change", on: true)]
      }
    }
    await store.send(.task) { $0.isLoading = true }
    await store.receive(\.loadFailed) {
      $0.isLoading = false
      $0.error = "Not yet"
      $0.needsDoor = true
    }
    #expect(store.state.needsDoor)
    await store.send(.doorTapped) {
      $0.door = KeyDoorFeature.State(server: server)
    }
    letIn.setValue(true)
    await store.send(.door(.presented(.finished))) {
      $0.door = nil
      $0.isLoading = true
      $0.error = nil
      $0.needsDoor = false
    }
    await store.receive(\.loaded) {
      $0.isLoading = false
      $0.capabilities = OpenCodeServerCapabilities(
        location: nil,
        mcpServers: [],
        skills: [OpenCodeAutocompleteSkill(id: "review", name: "review", description: "Reviews a change", on: true)],
        accounts: []
      )
    }
    #expect(store.state.skills.map(\.id) == ["review"])
  }

  @Test func stateWordsForEveryState() {
    #expect(OpenCodeMCPServer.Status.connected.connectorWords == "Ready")
    #expect(OpenCodeMCPServer.Status.pending.connectorWords == "Connecting")
    #expect(OpenCodeMCPServer.Status.needsAuth("").connectorWords == "Needs Sign-In")
    #expect(OpenCodeMCPServer.Status.disabled.connectorWords == "Off")
    #expect(OpenCodeMCPServer.Status.failed("exited").connectorWords == "Couldn’t Connect")
    #expect(OpenCodeMCPServer.Status.unknown("later").connectorWords == "Couldn’t Connect")

    #expect(OpenCodeMCPServer.Status.connected.connectorSwitchOn)
    #expect(OpenCodeMCPServer.Status.pending.connectorSwitchOn)
    #expect(!OpenCodeMCPServer.Status.needsAuth("").connectorSwitchOn)
    #expect(!OpenCodeMCPServer.Status.disabled.connectorSwitchOn)
    #expect(!OpenCodeMCPServer.Status.failed("exited").connectorSwitchOn)
    #expect(!OpenCodeMCPServer.Status.unknown("later").connectorSwitchOn)
  }

  @Test func onMissing() throws {
    let missing = try JSONDecoder().decode(
      OpenCodeAutocompleteSkill.self,
      from: Data(#"{"id":"review","name":"review","description":"Reviews a change"}"#.utf8)
    )
    #expect(missing.on == nil)
    #expect(missing.isOn, "An older computer's skill is On")

    let off = try JSONDecoder().decode(
      OpenCodeAutocompleteSkill.self,
      from: Data(#"{"id":"review","name":"review","on":false}"#.utf8)
    )
    #expect(off.on == false)
    #expect(!off.isOn)
  }

  @Test func anIDWithASlashAndSpaceIsEscapedOnce() async throws {
    #expect(OpenCodeClient.pathComponent("a/b c") == "a%2Fb%20c")
    let fixture = WireFixture { _ in .status(204) }
    defer { fixture.close() }
    try await OpenCodeClient.requestSetSkillEnabled(fixture.server, id: "a/b c", on: true)
    let request = try #require(fixture.requests.first)
    #expect(request.percentEncodedPath == "/api/experimental/skill/a%2Fb%20c/turn")
    let body = try request.json()
    #expect((body["on"] as? NSNumber)?.boolValue == true)
  }

  @Test func aChoiceShowsAtOnceAndARefusedOneIsTakenBack() async {
    let refuses = LockIsolated(false)
    let chosen = LockIsolated<[String]>([])
    let reads = OpenCodeMCPServer(name: "linear", status: .connected, may: .reads)
    let store = TestStore(initialState: connectorState([reads])) { ServerCapabilitiesFeature() } withDependencies: {
      $0.openCodeClient.setConnectorMay = { _, name, may throws(OpenCodeClientError) in
        if refuses.value { throw OpenCodeClientError(message: "Nope") }
        chosen.withValue { $0.append("\(name) \(may.rawValue)") }
      }
      $0.openCodeClient.mcpServers = { _ in [OpenCodeMCPServer(name: "linear", status: .connected, may: .ask)] }
    }
    await store.send(.connectorChosen(name: "linear", may: .reads))
    await store.send(.connectorChosen(name: "linear", may: .ask)) { $0.capabilities?.mcpServers[0].may = .ask }
    await store.finish()
    #expect(chosen.value == ["linear ask"])
    refuses.setValue(true)
    await store.send(.connectorChosen(name: "linear", may: .never)) { $0.capabilities?.mcpServers[0].may = .never }
    await store.receive(\.mcpChangeFailed) {
      $0.mcpError = "Couldn’t change linear"
      $0.isLoading = true
    }
    await store.receive(\.loaded) {
      $0.isLoading = false
      $0.capabilities?.mcpServers[0].may = .ask
    }
  }

  @Test func allowedFromAwayTakesAYesAndThePhonesOwnLock() async {
    let answer = LockIsolated(PhoneLock.Answer.stayedShut)
    let chosen = LockIsolated<[String]>([])
    let asks = OpenCodeMCPServer(name: "linear", status: .connected, may: .ask)
    let store = TestStore(initialState: connectorState([asks], server: away)) { ServerCapabilitiesFeature() } withDependencies: {
      $0.phoneLock.open = { _ in answer.value }
      $0.openCodeClient.setConnectorMay = { _, name, may throws(OpenCodeClientError) in chosen.withValue { $0.append("\(name) \(may.rawValue)") } }
    }
    await store.send(.connectorChosen(name: "linear", may: .allow)) { $0.allowing = "linear" }
    await store.send(.allowCancelled) { $0.allowing = nil }

    await store.send(.connectorChosen(name: "linear", may: .allow)) { $0.allowing = "linear" }
    await store.send(.allowConfirmed(name: "linear")) { $0.allowing = nil }
    await store.receive(\.lockAnswered)

    answer.setValue(.noLock)
    await store.send(.allowConfirmed(name: "linear"))
    await store.receive(\.lockAnswered) {
      $0.mcpError = "This phone has no passcode. Set one in iOS Settings, then choose Allowed again."
    }
    #expect(chosen.value.isEmpty)

    answer.setValue(.opened)
    await store.send(.allowConfirmed(name: "linear")) { $0.mcpError = nil }
    await store.receive(\.lockAnswered) { $0.capabilities?.mcpServers[0].may = .allow }
    await store.finish()
    #expect(chosen.value == ["linear allow"])

    // Ask and Never need neither, from away too.
    await store.send(.connectorChosen(name: "linear", may: .never)) { $0.capabilities?.mcpServers[0].may = .never }
    await store.finish()
    #expect(chosen.value == ["linear allow", "linear never"])
  }

  @Test func theChoiceIsReadFromTheComputerAndSentToOneDoor() async throws {
    let fixture = WireFixture { request in
      request.method == "GET"
        ? .json(status: 200, body: #"{"data":[{"name":"a","status":{"status":"connected"},"may":"never"},{"name":"b","status":{"status":"connected"}},{"name":"c","status":{"status":"connected"},"may":"later"}]}"#)
        : .status(204)
    }
    defer { fixture.close() }
    let servers = try await OpenCodeClient.requestMCPServers(fixture.server)
    #expect(servers.map(\.may) == [.never, nil, nil], "An older or a newer computer shows no choice")
    try await OpenCodeClient.requestSetConnectorMay(fixture.server, name: "a b", may: .allow)
    let request = try #require(fixture.requests.last)
    #expect(request.method == "PUT" && request.percentEncodedPath == "/api/experimental/mcp/a%20b/may")
    #expect(try request.json()["may"] as? String == "allow")
  }

  @Test func signInRefusedFromAway() async {
    let linear = OpenCodeMCPServer(name: "linear", status: .needsAuth("Sign in"), integrationID: "linear")
    let store = TestStore(initialState: connectorState([linear], server: away)) {
      ServerCapabilitiesFeature()
    } withDependencies: {
      $0.openCodeClient.startIntegrationOAuth = { _, _ throws(OpenCodeClientError) in
        Issue.record("A sign-in is never started from away")
        throw OpenCodeClientError(message: "no")
      }
    }
    #expect(store.state.signInOption(linear) == .changeAtComputer)
    #expect(store.state.signInOption(OpenCodeMCPServer(name: "github", status: .connected)) == nil)
    await store.send(.signInTapped("linear")) {
      $0.mcpError = "Sign in on \($0.server.friendlyName)"
    }

    let atHome = connectorState([linear])
    #expect(atHome.signInOption(linear) == .button)
    let noIntegration = connectorState([OpenCodeMCPServer(name: "linear", status: .needsAuth("Sign in"))])
    #expect(noIntegration.signInOption(noIntegration.capabilities!.mcpServers[0]) == .signInOnComputer)
  }

  @Test func oldPageStillWorks() async {
    let capabilities = OpenCodeServerCapabilities(
      location: "/Users/kit",
      mcpServers: [
        OpenCodeMCPServer(name: "github", status: .connected),
        OpenCodeMCPServer(name: "playwright", status: .disabled),
      ],
      skills: [skill()],
      accounts: []
    )
    let store = TestStore(initialState: ServerCapabilitiesFeature.State(server: server)) {
      ServerCapabilitiesFeature()
    } withDependencies: {
      $0.openCodeClient.serverCapabilities = { _ in capabilities }
    }
    await store.send(.task) { $0.isLoading = true }
    await store.receive(\.loaded) {
      $0.isLoading = false
      $0.capabilities = capabilities
    }
    #expect(store.state.page == .overview)
    #expect(store.state.mcpServers.map(\.name) == ["github", "playwright"])
    #expect(store.state.problems.isEmpty)
    #expect(store.state.skills.map(\.id) == ["review"])
  }
}
