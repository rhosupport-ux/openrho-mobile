import ComposableArchitecture
import CryptoKit
import Foundation
import Testing
@testable import OpenCode

/// What the phone sends to the key door, and which requests carry its proof.
struct KeyDoorWireTests {
  nonisolated private static let computer = KeyDoor.encode(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
  nonisolated private static let nonce = KeyDoor.random32()
  nonisolated private static let refused = WireFixture.Reply.json(status: 403, body: #"{"_tag":"ForbiddenError","message":"Not let in"}"#)
  nonisolated private static let notLetIn = WireFixture.Reply.json(status: 403, body: #"{"error":"phone_not_let_in"}"#)
  nonisolated private static func lock(_ computer: String = Self.computer) -> WireFixture.Reply {
    .json(status: 200, body: #"{"computerKey":"\#(computer)","door":"\#(nonce)","at":1800000000000}"#)
  }
  nonisolated private static func reveal(_ computer: String = Self.computer, proof: String? = nil) -> WireFixture.Reply {
    .json(status: 200, body: #"{"computerKey":"\#(computer)","computerNonce":"\#(nonce)"\#(proof.map { #","proof":"\#($0)""# } ?? "")}"#)
  }
  nonisolated private static var commitment: WireFixture.Reply {
    .json(status: 200, body: #"{"commitment":"\#(KeyDoor.commit(computer, nonce) ?? "")"}"#)
  }

  private let client = KeyDoorClient.liveValue
  private let add = KeyDoor.Request.add(.openai, key: "sk-test-SYNTHETIC")

  private func away(_ fixture: WireFixture) -> OpenCodeServer {
    OpenCodeServer(url: "https://\(fixture.host)/v1/machines/m1/c", username: "", password: "", name: "Desk")
  }
  private func letIn() {
    @Shared(.keyDoor) var keys
    $keys.withLock {
      var fresh = KeyDoorKeys.fresh()
      fresh.computers = [Self.computer]
      $0 = fresh
    }
  }
  private var saved: KeyDoorKeys? {
    @SharedReader(.keyDoor) var keys
    return keys
  }
  private func scanned() throws -> KeyDoor.Scanned {
    try #require(KeyDoor.Scanned(scanned: "openrho://door?k=\(Self.computer)&s=\(KeyDoor.random32())"))
  }
  private func steps(_ fixture: WireFixture) -> [String] {
    fixture.requests.map { String($0.path.split(separator: "/").last ?? "") }
  }

  @Test func theDigitsAreShownAndNothingIsSavedYet() async throws {
    let fixture = WireFixture { $0.path.hasSuffix("/start") ? Self.commitment : Self.reveal() }
    defer { fixture.close() }
    let meeting = try await client.meet(away(fixture), "Phone")
    let shown = KeyDoor.Reveal(computerKey: Self.computer, computerNonce: Self.nonce)
    #expect(meeting.digits == KeyDoor.digits(shown, meeting.opening.hello))
    #expect(fixture.requests.map(\.route) == [
      "POST /v1/machines/m1/c/api/experimental/key-door/start", "POST /v1/machines/m1/c/api/experimental/key-door/offer",
    ])
    #expect(try fixture.requests[1].json()["proof"] == nil, "no proof without a scan")
    #expect(saved == nil)
  }

  @Test func aCloudThatSwapsTheKeyOrSaysYesItselfGetsNowhere() async throws {
    let cloud = KeyDoor.encode(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
    let swapping = WireFixture { $0.path.hasSuffix("/start") ? Self.commitment : Self.reveal(cloud, proof: KeyDoor.random32()) }
    defer { swapping.close() }
    let code = try scanned()
    await #expect(throws: KeyDoorError.notThatComputer) { try await client.meet(away(swapping), "Phone") }
    await #expect(throws: KeyDoorError.notThatComputer) { try await client.scan(away(swapping), code, "Phone") }
    // A relay strips the proof to push the person to the typed way: nothing else is asked for.
    let stripping = WireFixture { _ in Self.reveal() }
    defer { stripping.close() }
    await #expect(throws: KeyDoorError.notThatComputer) { try await client.scan(away(stripping), code, "Phone") }
    #expect(steps(stripping) == ["offer"])
    #expect(saved == nil)
  }

  @Test func aScannedCodeGivesTheKeysToSave() async throws {
    let code = try scanned()
    let fixture = WireFixture { request in
      guard let hello = try? JSONDecoder().decode(KeyDoor.Hello.self, from: request.body), hello.proof == KeyDoor.scanProof(code, hello)
      else { return Self.refused }
      return Self.reveal(proof: KeyDoor.scanAnswer(code, hello))
    }
    defer { fixture.close() }
    #expect(try await client.scan(away(fixture), code, "Phone").computers == [Self.computer])
    #expect(!String(decoding: fixture.requests[0].body, as: UTF8.self).contains(code.secret), "the secret stays on the phone")
  }

  @Test(arguments: [
    ("ForbiddenError", KeyDoorError.closed), ("machine_scope", .unsupported), ("other", nil),
  ] as [(String, KeyDoorError?)])
  func aClosedDoorAndAnOldComputerAreToldApart(reason: String, expected: KeyDoorError?) async {
    let fixture = WireFixture { _ in .json(status: 403, body: #"{"error":"\#(reason)"}"#) }
    defer { fixture.close() }
    let error = await #expect(throws: KeyDoorError.self) { try await client.meet(away(fixture), "Phone") }
    if let expected { #expect(error == expected) } else if case .request? = error {} else { Issue.record("\(String(describing: error))") }
  }

  @Test(arguments: [
    ("key_gone", KeyDoorError.keyGone), ("key_format", .keyFormat), ("key_refused", .keyRefused), ("provider_unknown", .keyRefused),
  ])
  func aRefusedKeySaysWhy(kind: String, expected: KeyDoorError) async {
    letIn()
    let fixture = WireFixture {
      $0.path.hasSuffix("/lock") ? Self.lock() : .json(status: 400, body: #"{"_tag":"InvalidRequestError","message":"m","kind":"\#(kind)"}"#)
    }
    defer { fixture.close() }
    await #expect(throws: expected) { try await client.send(away(fixture), add) }
  }

  @Test func aKeyIsSentSealedOnceAndOnlyToAComputerThatLetThisPhoneIn() async throws {
    let fixture = WireFixture { $0.path.hasSuffix("/lock") ? Self.lock() : .status(204) }
    defer { fixture.close() }
    await #expect(throws: KeyDoorError.notLetIn, "before the first time") { try await client.send(away(fixture), add) }
    #expect(fixture.requests.isEmpty)
    letIn()
    try await client.send(away(fixture), add)
    try await client.arrive(away(fixture))
    #expect(steps(fixture) == ["lock", "send", "lock", "send"])
    #expect(try fixture.requests[3].json()["action"] as? String == "ask")
    #expect(!fixture.requests.contains { String(decoding: $0.body, as: UTF8.self).contains("SYNTHETIC") })
    // Another key in the lock's place: nothing is sent at all.
    let other = KeyDoor.encode(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
    let swapped = WireFixture { $0.path.hasSuffix("/lock") ? Self.lock(other) : .status(204) }
    defer { swapped.close() }
    await #expect(throws: KeyDoorError.notLetIn) { try await client.send(away(swapped), add) }
    #expect(steps(swapped) == ["lock"])
  }

  @Test func fromAwayTheListsCarryAProofForThatOneRequest() async throws {
    letIn()
    let fixture = WireFixture { $0.path.hasSuffix("/lock") ? Self.lock() : .json(status: 200, body: "{}") }
    defer { fixture.close() }
    let server = away(fixture)
    _ = try await OpenCodeClient.perform(path: "/api/skill", query: [URLQueryItem(name: "location[directory]", value: "/home/me")], server: server)
    _ = try await OpenCodeClient.perform(path: "/api/mcp", server: server)
    _ = try await OpenCodeClient.perform(path: "/api/experimental/mcp/search/connect", method: "POST", server: server)
    _ = try await OpenCodeClient.perform(
      path: "/api/experimental/skill/review/turn", method: "POST", body: Data(#"{"on":false}"#.utf8), server: server
    )
    _ = try await OpenCodeClient.perform(path: "/api/vcs/pull-request", query: [URLQueryItem(name: "state", value: "all")], server: server)
    _ = try await OpenCodeClient.perform(path: "/api/experimental/push/device/an-id", method: "PUT", body: Data("{}".utf8), server: server)
    _ = try await OpenCodeClient.perform(path: "/api/experimental/push/device/an-id", method: "DELETE", server: server)
    _ = try await OpenCodeClient.perform(path: "/api/vcs/pushed", server: server)
    _ = try await OpenCodeClient.perform(path: "/api/experimental/mcp/search/may", method: "PUT", body: Data("{}".utf8), server: server)
    _ = try await OpenCodeClient.perform(path: "/api/experimental/automation", server: server)
    _ = try await OpenCodeClient.perform(path: "/api/experimental/automation/aut_1/pause", method: "POST", server: server)
    _ = try await OpenCodeClient.perform(path: "/api/experimental/automation/aut_1/resume", method: "POST", server: server)
    _ = try await OpenCodeClient.perform(path: "/api/experimental/automation/aut_1", method: "DELETE", server: server)
    _ = try await OpenCodeClient.perform(path: "/api/session", server: server)
    _ = try await OpenCodeClient.perform(path: "/api/vcs/status", server: server)
    // At home the computer knows the phone by its own password.
    _ = try await OpenCodeClient.perform(path: "/api/mcp", server: fixture.server)
    let proofs = fixture.requests.filter { !$0.path.hasSuffix("/lock") }.map { $0.headers[KeyDoor.askHeader] }
    try #require(proofs.count == 16)
    #expect(Set(proofs[..<13].compactMap { $0 }).count == 13, "each its own")
    #expect(proofs[13...].allSatisfy { $0 == nil })
    #expect(steps(fixture).count { $0 == "lock" } == 1, "one lock for all of them")
  }

  @Test func aRestartedComputerIsAskedAgainOnceAndAPhoneOffTheListIsToldSo() async throws {
    letIn()
    let answers = LockIsolated(0)
    let restarted = WireFixture { request in
      if request.path.hasSuffix("/lock") { return Self.lock() }
      return answers.withValue { $0 += 1; return $0 } == 1 ? Self.notLetIn : .json(status: 200, body: "{}")
    }
    defer { restarted.close() }
    _ = try await OpenCodeClient.perform(path: "/api/mcp", server: away(restarted))
    #expect(steps(restarted) == ["lock", "mcp", "lock", "mcp"])

    let removed = WireFixture { $0.path.hasSuffix("/lock") ? Self.refused : Self.notLetIn }
    defer { removed.close() }
    let error = await #expect(throws: OpenCodeClientError.self) { try await OpenCodeClient.perform(path: "/api/mcp", server: away(removed)) }
    #expect(error?.isPhoneNotLetIn == true)
    #expect(steps(removed) == ["lock", "mcp"])
  }
}
