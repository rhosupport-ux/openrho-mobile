import ComposableArchitecture
import CryptoKit
import Foundation
import Testing
@testable import OpenCode

/// Settings › Keys: the list, Add a Key, picking one, and every refusal.
@MainActor
struct KeysFeatureTests {
  private let away = OpenCodeServer(
    url: "https://relay.test/v1/machines/m1/c", username: "", password: "", name: "Studio"
  )
  private let home = OpenCodeServer(
    url: "http://127.0.0.1:4096", username: "opencode", password: "pw", name: "Studio"
  )

  private var noDoor: KeyDoorClient {
    KeyDoorClient(
      meet: { _, _ throws(KeyDoorError) in throw .closed },
      scan: { _, _, _ throws(KeyDoorError) in throw .closed },
      send: { _, _ throws(KeyDoorError) in throw .closed },
      arrive: { _ throws(KeyDoorError) in throw .closed }
    )
  }

  private func openAI(
    keys: [(id: String, label: String)] = [("cred_1", "default")],
    active: String? = "cred_1",
    offersKey: Bool = true
  ) -> OpenCodeIntegration {
    OpenCodeIntegration(
      id: "openai",
      name: "OpenAI",
      methods: offersKey ? [.init(id: "key", type: "key", label: nil)] : [],
      accounts: keys.map {
        OpenCodeAccount(
          integrationID: "openai", provider: "OpenAI", label: $0.label, method: .key, credentialID: $0.id
        )
      },
      activeCredentialID: active
    )
  }

  private func google() -> OpenCodeIntegration {
    OpenCodeIntegration(
      id: "google",
      name: "Google",
      methods: [.init(id: "key", type: "key", label: nil)],
      accounts: [
        OpenCodeAccount(
          integrationID: "google", provider: "Google", label: "default", method: .key, credentialID: "cred_g"
        )
      ],
      activeCredentialID: "cred_g"
    )
  }

  private func anthropicOAuth() -> OpenCodeIntegration {
    OpenCodeIntegration(
      id: "anthropic",
      name: "Anthropic",
      methods: [.init(id: "oauth", type: "oauth", label: nil)],
      accounts: [
        OpenCodeAccount(integrationID: "anthropic", provider: "Anthropic", label: "default", method: .oauth)
      ],
      activeCredentialID: nil
    )
  }

  private func makeStore(
    _ server: OpenCodeServer,
    door: KeyDoorClient? = nil,
    integrations: @escaping @Sendable (OpenCodeServer) async throws(OpenCodeClientError) -> [OpenCodeIntegration] = { _ in [] },
    connect: @escaping @Sendable (OpenCodeServer, String, String) async throws(OpenCodeClientError) -> Void = { _, _, _ in },
    activate: @escaping @Sendable (OpenCodeServer, String) async throws(OpenCodeClientError) -> Void = { _, _ in }
  ) -> TestStoreOf<KeysFeature> {
    let client = door ?? noDoor
    return TestStore(initialState: KeysFeature.State(server: server)) {
      KeysFeature()
    } withDependencies: {
      $0.keyDoor = client
      $0.openCodeClient.integrations = integrations
      $0.openCodeClient.connectIntegrationKey = connect
      $0.openCodeClient.activateIntegrationCredential = activate
    }
  }

  private func resetKeys() {
    @Shared(.keyDoor) var keys
    $keys.withLock { $0 = nil }
  }

  private func link() -> String {
    "openrho://door?k=\(KeyDoor.encode(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation))&s=\(KeyDoor.random32())"
  }

  @Test func loadsTheMakersTheComputerLists() async {
    let list = [openAI(keys: [("cred_1", "default"), ("cred_2", "Work")]), google(), anthropicOAuth()]
    let store = makeStore(away, integrations: { _ in list })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(list)) {
      $0.isLoading = false
      $0.makers = KeysFeature.makers(from: list, away: true, previous: nil)
    }
    #expect(store.state.keyMakers.map(\.id) == ["openai", "google"])
    #expect(store.state.keyMakers.first?.keys.count == 2)
    #expect(store.state.keyMakers.first?.activeID == "cred_1")
    #expect(store.state.addableMakers.map(\.id) == ["openai", "google"])
    await store.finish()
  }

  @Test func nothingYetOffersAddAKey() async throws {
    let list = [openAI(keys: [], active: nil)]
    let store = makeStore(home, integrations: { _ in list })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(list)) {
      $0.isLoading = false
      $0.makers = KeysFeature.makers(from: list, away: false, previous: nil)
    }
    #expect(store.state.keyMakers.isEmpty)
    #expect(store.state.addableMakers.map(\.id) == ["openai"])
    let maker = try #require(store.state.addableMakers.first)
    await store.send(.addKeyTapped) { $0.sheet = .key(maker) }
    await store.finish()
  }

  @Test func theComputerCannotBeReachedSaysSo() async {
    let error = OpenCodeClientError.unreachable(.timedOut)
    let store = makeStore(away, integrations: { _ throws(OpenCodeClientError) in throw error })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loadFailed(error)) {
      $0.isLoading = false
      $0.error = .unreachable("Studio")
    }
    await store.finish()
  }

  @Test func aComputerTooOldSaysWhatToUpdate() async {
    let error = OpenCodeClientError(message: "The server returned HTTP 404.", statusCode: 404)
    let store = makeStore(away, integrations: { _ throws(OpenCodeClientError) in throw error })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loadFailed(error)) {
      $0.isLoading = false
      $0.error = .tooOld
    }
    await store.finish()
  }

  @Test func fromAwayWithoutBeingLetInOffersTheDoor() async {
    let error = OpenCodeClientError(message: "Forbidden", statusCode: 403, refusal: "phone_not_let_in")
    let store = makeStore(away, integrations: { _ throws(OpenCodeClientError) in throw error })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loadFailed(error)) {
      $0.isLoading = false
      $0.needsDoor = true
      $0.makers = nil
    }
    await store.send(.doorTapped) { $0.door = KeyDoorFeature.State(server: self.away) }
    #expect(store.state.door?.step == .scan)
    await store.send(.door(.presented(.closed))) { $0.door = nil }
    await store.finish()
  }

  @Test func letInThenAdd() async {
    resetKeys()
    defer { resetKeys() }
    let list = [openAI()]
    let maker = KeysFeature.makers(from: list, away: true, previous: nil)[0]
    let loads = LockIsolated(0)
    var keys = KeyDoorKeys.fresh()
    keys.computers = [KeyDoor.random32()]
    let added = LockIsolated<String?>(nil)
    let door = KeyDoorClient(
      meet: { _, _ throws(KeyDoorError) in throw .closed },
      scan: { [keys] _, _, _ in keys },
      send: { _, request in
        if case let .add(provider, key) = request {
          added.setValue("add \(provider.rawValue) \(key)")
        }
      },
      arrive: { _ in }
    )
    let store = makeStore(away, door: door, integrations: { _ throws(OpenCodeClientError) in
      if loads.withValue({ $0 += 1; return $0 }) == 1 {
        throw OpenCodeClientError(message: "Forbidden", statusCode: 403, refusal: "phone_not_let_in")
      }
      return list
    })

    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loadFailed(OpenCodeClientError(message: "Forbidden", statusCode: 403, refusal: "phone_not_let_in"))) {
      $0.isLoading = false
      $0.needsDoor = true
      $0.makers = nil
    }
    await store.send(.doorTapped) { $0.door = KeyDoorFeature.State(server: self.away) }
    await store.send(.door(.presented(.codeRead(link())))) {
      $0.door?.step = .connecting(done: 0)
    }
    await store.receive(.door(.presented(.proven(keys)))) {
      $0.door?.step = .connecting(done: 1)
      $0.door?.isIn = true
      $0.door?.celebration = .big
    }
    await store.receive(.door(.presented(.arrived))) {
      $0.door?.step = .connected
    }
    await store.send(.door(.presented(.finished))) {
      $0.door = nil
      $0.isLoading = true
      $0.needsDoor = false
    }
    await store.receive(.loaded(list)) {
      $0.isLoading = false
      $0.makers = [maker]
    }
    await store.send(.addKeyTapped) { $0.sheet = .key(maker) }
    await store.send(.keySubmitted(" sk-test-SYNTHETIC ")) { $0.sheet = .saving(maker) }
    await store.receive(.keySaved("openai")) {
      $0.sheet = .done(maker)
      $0.saved = 1
      $0.isLoading = true
    }
    await store.receive(.loaded(list)) { $0.isLoading = false }
    await store.send(.sheetClosed) { $0.sheet = nil }
    await store.finish()
    #expect(added.value == "add openai sk-test-SYNTHETIC")
    #expect(store.state.saved == 1)
  }

  @Test func atHomeTheOrdinaryCallAddsTheKey() async {
    let list = [openAI(keys: [], active: nil)]
    let maker = KeysFeature.makers(from: list, away: false, previous: nil)[0]
    let added = LockIsolated<String?>(nil)
    let store = makeStore(
      home,
      integrations: { _ in list },
      connect: { _, integrationID, key in added.setValue("\(integrationID)|\(key)") }
    )

    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(list)) {
      $0.isLoading = false
      $0.makers = [maker]
    }
    await store.send(.addKeyTapped) { $0.sheet = .key(maker) }
    await store.send(.keySubmitted("sk-test-SYNTHETIC")) { $0.sheet = .saving(maker) }
    let described = String(reflecting: store.state) + String(describing: store.state)
    #expect(!described.contains("SYNTHETIC"))
    await store.receive(.keySaved("openai")) {
      $0.sheet = .done(maker)
      $0.saved = 1
      $0.isLoading = true
    }
    await store.receive(.loaded(list)) { $0.isLoading = false }
    await store.send(.sheetClosed) { $0.sheet = nil }
    await store.finish()
    #expect(added.value == "openai|sk-test-SYNTHETIC")
    let closed = String(reflecting: store.state) + String(describing: store.state)
    #expect(!closed.contains("SYNTHETIC"))
  }

  @Test func theKeyIsGoneFromTheStateAfterSendingAndAfterClosing() async {
    let list = [openAI(keys: [], active: nil)]
    let maker = KeysFeature.makers(from: list, away: false, previous: nil)[0]
    let store = makeStore(home, integrations: { _ in list }, connect: { _, _, _ in })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(list)) {
      $0.isLoading = false
      $0.makers = [maker]
    }
    await store.send(.addKeyTapped) { $0.sheet = .key(maker) }
    await store.send(.keySubmitted("sk-test-SYNTHETIC")) { $0.sheet = .saving(maker) }
    #expect(!String(reflecting: store.state).contains("SYNTHETIC"))
    await store.receive(.keySaved("openai")) {
      $0.sheet = .done(maker)
      $0.saved = 1
      $0.isLoading = true
    }
    await store.receive(.loaded(list)) { $0.isLoading = false }
    #expect(!String(reflecting: store.state).contains("SYNTHETIC"))
    await store.send(.sheetClosed) { $0.sheet = nil }
    #expect(!String(reflecting: store.state).contains("SYNTHETIC"))
    await store.finish()
  }

  @Test func aRefusedKeySaysWhy() async {
    resetKeys()
    defer { resetKeys() }
    let list = [openAI(keys: [], active: nil)]
    let maker = KeysFeature.makers(from: list, away: true, previous: nil)[0]
    let door = KeyDoorClient(
      meet: { _, _ throws(KeyDoorError) in throw .closed },
      scan: { _, _, _ throws(KeyDoorError) in throw .closed },
      send: { _, _ throws(KeyDoorError) in throw .keyRefused },
      arrive: { _ in }
    )
    let store = makeStore(away, door: door, integrations: { _ in list })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(list)) {
      $0.isLoading = false
      $0.makers = [maker]
    }
    await store.send(.addKeyTapped) { $0.sheet = .key(maker) }
    await store.send(.keySubmitted("sk-test-SYNTHETIC")) { $0.sheet = .saving(maker) }
    await store.receive(.keyRefused(makerID: "openai", message: "Studio couldn’t save that key.", needsDoor: false)) {
      $0.sheet = .refused(maker, "Studio couldn’t save that key.")
    }
    await store.finish()
    #expect(store.state.saved == 0)
  }

  @Test func aKeyThatDoesNotLookLikeOne() async {
    let list = [openAI(keys: [], active: nil)]
    let maker = KeysFeature.makers(from: list, away: false, previous: nil)[0]
    let store = makeStore(
      home,
      integrations: { _ in list },
      connect: { _, _, _ throws(OpenCodeClientError) in
        throw OpenCodeClientError(message: "Bad", statusCode: 400, refusal: "key_format")
      }
    )
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(list)) {
      $0.isLoading = false
      $0.makers = [maker]
    }
    await store.send(.addKeyTapped) { $0.sheet = .key(maker) }
    await store.send(.keySubmitted("nope")) { $0.sheet = .saving(maker) }
    await store.receive(.keyRefused(makerID: "openai", message: "That doesn’t look like an API key.", needsDoor: false)) {
      $0.sheet = .refused(maker, "That doesn’t look like an API key.")
    }
    // Try Again sends what is pasted next.
    await store.send(.keySubmitted("nope")) { $0.sheet = .saving(maker) }
    await store.receive(.keyRefused(makerID: "openai", message: "That doesn’t look like an API key.", needsDoor: false)) {
      $0.sheet = .refused(maker, "That doesn’t look like an API key.")
    }
    await store.finish()
  }

  @Test func aKeyFromTheComputersEnvironmentIsListedAndNotPickable() {
    let integration = OpenCodeIntegration(
      id: "openai", name: "OpenAI", methods: [],
      accounts: [OpenCodeAccount(integrationID: "openai", provider: "OpenAI", label: "OPENAI_API_KEY", method: .environment)],
      activeCredentialID: nil
    )
    let maker = KeysFeature.makers(from: [integration], away: false, previous: nil)[0]
    #expect(maker.keys.map(\.title) == ["From OPENAI_API_KEY"])
    #expect(maker.keys.allSatisfy { !$0.canPick })
    #expect(maker.activeID == maker.keys.first?.id)
  }

  @Test func theComputersOwnRoutesAndTheFirstKeyIsInUse() async throws {
    let fixture = WireFixture { request in
      switch request.route {
      case "GET /api/integration":
        .json(status: 200, body: """
          {"location":{"directory":"/Users/kit"},"data":[
            {"id":"openai","name":"OpenAI","methods":[{"type":"key","label":"API key"}],"connections":[
              {"type":"credential","id":"cred_2","label":"work","method":"key"},
              {"type":"credential","id":"cred_1","label":"default","method":"key"}]}
          ]}
          """)
      case "POST /api/integration/openai/connect/key", "POST /api/credential/cred_1/activate": .status(204)
      default: .status(404)
      }
    }
    defer { fixture.close() }
    let list = try await OpenCodeClient.requestIntegrations(fixture.server)
    #expect(list.first?.offersKey == true)
    let maker = try #require(KeysFeature.makers(from: list, away: false, previous: nil).first)
    #expect(maker.keys.map(\.id) == ["cred_2", "cred_1"])
    #expect(maker.activeID == "cred_2")
    try await OpenCodeClient.requestConnectIntegrationKey(fixture.server, integrationID: "openai", key: "sk-test-SYNTHETIC")
    try await OpenCodeClient.requestActivateIntegrationCredential(fixture.server, credentialID: "cred_1")
  }

  @Test func pickingASavedKeyUsesTheDoorFromAway() async {
    resetKeys()
    defer { resetKeys() }
    let first = openAI(keys: [("cred_1", "default"), ("cred_2", "Work")], active: "cred_1")
    let second = openAI(keys: [("cred_1", "default"), ("cred_2", "Work")], active: "cred_2")
    let picks = LockIsolated<[String]>([])
    let door = KeyDoorClient(
      meet: { _, _ throws(KeyDoorError) in throw .closed },
      scan: { _, _, _ throws(KeyDoorError) in throw .closed },
      send: { _, request in
        if case let .pick(provider, credentialID) = request {
          picks.withValue { $0.append("\(provider.rawValue)|\(credentialID)") }
        }
      },
      arrive: { _ in }
    )
    let loads = LockIsolated(0)
    let store = makeStore(away, door: door, integrations: { _ in
      loads.withValue { $0 += 1 }
      return loads.value == 1 ? [first] : [second]
    })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded([first])) {
      $0.isLoading = false
      $0.makers = KeysFeature.makers(from: [first], away: true, previous: nil)
    }
    await store.send(.keyPicked(makerID: "openai", keyID: "cred_2")) {
      $0.pickingID = "cred_2"
    }
    var picked = KeysFeature.makers(from: [first], away: true, previous: nil)
    picked[0].activeID = "cred_2"
    await store.receive(.keyPickedDone(makerID: "openai", keyID: "cred_2")) {
      $0.pickingID = nil
      $0.makers = picked
      $0.isLoading = true
    }
    await store.receive(.loaded([second])) { $0.isLoading = false }
    await store.finish()
    #expect(picks.value == ["openai|cred_2"])
  }

  @Test func pickingAtHomeActivatesTheCredential() async {
    let first = openAI(keys: [("cred_1", "default"), ("cred_2", "Work")], active: "cred_1")
    let second = openAI(keys: [("cred_1", "default"), ("cred_2", "Work")], active: "cred_2")
    let activated = LockIsolated<String?>(nil)
    let loads = LockIsolated(0)
    let store = makeStore(
      home,
      integrations: { _ in
        loads.withValue { $0 += 1 }
        return loads.value == 1 ? [first] : [second]
      },
      activate: { _, credentialID in activated.setValue(credentialID) }
    )
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded([first])) {
      $0.isLoading = false
      $0.makers = KeysFeature.makers(from: [first], away: false, previous: nil)
    }
    await store.send(.keyPicked(makerID: "openai", keyID: "cred_2")) { $0.pickingID = "cred_2" }
    var picked = KeysFeature.makers(from: [first], away: false, previous: nil)
    picked[0].activeID = "cred_2"
    await store.receive(.keyPickedDone(makerID: "openai", keyID: "cred_2")) {
      $0.pickingID = nil
      $0.makers = picked
      $0.isLoading = true
    }
    await store.receive(.loaded([second])) { $0.isLoading = false }
    await store.finish()
    #expect(activated.value == "cred_2")
  }

  @Test func aDoorErrorThatNeedsLettingInOffersTheDoor() async {
    resetKeys()
    defer { resetKeys() }
    let list = [openAI(keys: [], active: nil)]
    let maker = KeysFeature.makers(from: list, away: true, previous: nil)[0]
    let door = KeyDoorClient(
      meet: { _, _ throws(KeyDoorError) in throw .closed },
      scan: { _, _, _ throws(KeyDoorError) in throw .closed },
      send: { _, _ throws(KeyDoorError) in throw .notLetIn },
      arrive: { _ in }
    )
    let store = makeStore(away, door: door, integrations: { _ in list })
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(list)) {
      $0.isLoading = false
      $0.makers = [maker]
    }
    await store.send(.addKeyTapped) { $0.sheet = .key(maker) }
    await store.send(.keySubmitted("sk-test-SYNTHETIC")) { $0.sheet = .saving(maker) }
    await store.receive(.keyRefused(makerID: "openai", message: "Studio doesn’t know this phone yet. Let it add keys first.", needsDoor: true)) {
      $0.sheet = nil
      $0.needsDoor = true
      $0.makers = nil
    }
    await store.finish()
  }
}
