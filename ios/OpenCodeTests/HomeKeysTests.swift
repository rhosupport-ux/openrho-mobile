import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// The empty chat's Add a Key, and the chats it fills once a key is saved.
@MainActor
struct HomeKeysTests {
  private let server = OpenCodeServer(
    url: "http://127.0.0.1:4096", username: "opencode", password: "pw", name: "Studio"
  )
  private let session = OpenCodeSession(
    id: "ses_1", title: "Chat", projectID: "proj", directory: "/work", updatedAt: .now
  )

  private func state() -> HomeFeature.State {
    var state = HomeFeature.State(
      server: server, snapshot: .init(projects: [], sessions: [session], activeSessionIDs: [])
    )
    state.sessionDetail = SessionFeature.State(server: server, session: session, cachedItems: [])
    state.sessionDetail?.starterPrompts = ["Look around"]
    return state
  }

  @Test func aChatWithoutAModelOpensKeys() async {
    let store = TestStore(initialState: state()) { HomeFeature() } withDependencies: {
      $0.openCodeClient.pendingInputs = { _, _ in [] }
      $0.openCodeClient.familyPendingRequests = { _, _, _ in .init(permissions: [], forms: []) }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.sessionDetail(.presented(.addKeyTapped)))
    await store.receive(.sessionDetail(.presented(.delegate(.openKeysSettings))))
    #expect(store.state.isSettingsShown)
    #expect(store.state.settingsKeys)
    await store.finish()
  }

  @Test func aSavedKeyAsksTheChatForModelsAgain() async {
    let model = OpenCodeModel(modelID: "gpt", providerID: "openai", name: "")
    let catalog = OpenCodeModelCatalog(models: [model], defaultModel: nil)
    let store = TestStore(initialState: state()) { HomeFeature() } withDependencies: {
      $0.openCodeClient.modelCatalog = { _, _ in catalog }
      $0.openCodeClient.pendingInputs = { _, _ in [] }
      $0.openCodeClient.familyPendingRequests = { _, _, _ in .init(permissions: [], forms: []) }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.settingsKeysSaved)
    await store.receive(.sessionDetail(.presented(.catalogChanged(.models))))
    await store.receive(.sessionDetail(.presented(.modelsResponse(.success(catalog)))))
    #expect(store.state.sessionDetail?.models.map(\.modelID) == ["gpt"])
    await store.finish()
  }
}
