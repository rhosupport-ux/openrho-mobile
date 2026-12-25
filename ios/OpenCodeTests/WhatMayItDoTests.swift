import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
struct WhatMayItDoTests {
  private let server = OpenCodeServer(url: "http://localhost:9", username: "", password: "")
  private let folder = GuardGrant(id: "g1", allows: "git push", scope: "folder", folder: "/home/me/shop")
  private let everywhere = GuardGrant(id: "g2", allows: "npm install", scope: "everywhere")

  @Test func theListLoadsAndOneYesIsTakenBack() async {
    let removed = LockIsolated<[String]>([])
    let page = WhatMayItDoFeature.Page(
      everywhere: GuardState(now: .init(mode: .big), from: "everything"), grants: [folder, everywhere]
    )
    let store = TestStore(initialState: WhatMayItDoFeature.State(server: server)) {
      WhatMayItDoFeature()
    } withDependencies: {
      $0.openCodeClient.guardEverywhere = { _ in page.everywhere }
      $0.openCodeClient.guardGrants = { _ in page.grants }
      $0.openCodeClient.removeGuardGrant = { _, id in removed.withValue { $0.append(id) } }
      $0.haptics = .recording(LockIsolated<[String]>([]))
    }
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(.success(page))) {
      $0.isLoading = false
      $0.hasLoaded = true
      $0.everywhere = page.everywhere
      $0.grants = page.grants
    }
    await store.send(.takenBack(folder)) { $0.grants = [self.everywhere] }
    await store.finish()
    #expect(removed.value == ["g1"])
    #expect(folder.place == "In the folder shop")
  }

  @Test func aYesTheComputerKeptStandsInTheListAgain() async {
    var state = WhatMayItDoFeature.State(server: server)
    state.grants = [folder, everywhere]
    let failure = OpenCodeClientError(message: "Your computer can’t be reached.")
    let store = TestStore(initialState: state) {
      WhatMayItDoFeature()
    } withDependencies: {
      $0.openCodeClient.removeGuardGrant = { _, _ throws(OpenCodeClientError) in throw failure }
      $0.haptics = .recording(LockIsolated<[String]>([]))
    }
    await store.send(.takenBack(folder)) { $0.grants = [self.everywhere] }
    await store.receive(.takeBackFailed(folder, at: 0, failure)) {
      $0.grants = [self.folder, self.everywhere]
      $0.error = failure.message
    }
  }

  @Test func anOlderComputerSaysSoInsteadOfAnEmptyList() async {
    let store = TestStore(initialState: WhatMayItDoFeature.State(server: server)) {
      WhatMayItDoFeature()
    } withDependencies: {
      $0.openCodeClient.guardEverywhere = { _ in nil }
    }
    await store.send(.task) { $0.isLoading = true }
    await store.receive(.loaded(.success(.init()))) {
      $0.isLoading = false
      $0.hasLoaded = true
    }
  }

  @Test func anOlderComputerFromAwayRefusesAndCountsAsOlder() async throws {
    let fixture = WireFixture { _ in .json(status: 403, body: #"{"error":"machine_scope"}"#) }
    defer { fixture.close() }
    #expect(try await OpenCodeClient.requestGuardEverywhere(fixture.server) == nil)
    #expect(try await OpenCodeClient.requestGuardState(fixture.server, sessionID: "ses_1") == nil)
  }

  @Test func theComputersOwnChangeIsHeard() throws {
    func event(_ frame: String) throws -> OpenCodeServerEvent? {
      try OpenCodeClient.decodeStreamFrame(Data(frame.utf8), decoder: JSONDecoder())
    }
    #expect(try event(#"{"type":"guard.updated","data":{"sessionID":"ses_1"}}"#) == .guardChanged(sessionID: "ses_1"))
    #expect(try event(#"{"type":"guard.updated","data":{}}"#) == .guardChanged(sessionID: nil))
  }
}
