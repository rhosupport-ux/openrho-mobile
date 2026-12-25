// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

nonisolated private func lifecycleConfiguration() -> RhoVoiceConfiguration {
  RhoVoiceConfiguration(gateway: "https://voice.example", token: "account-token")!
}

nonisolated private func lifecycleSessionConfig() -> RealtimeSessionConfig {
  var config = RealtimeSessionConfig(engine: .rhobearOmni, instructions: "test", tools: [])
  config.rhoConfiguration = lifecycleConfiguration()
  config.rhoTargetServerID = "server-1"
  config.rhoTargetSessionID = "session-1"
  return config
}

nonisolated private func lifecycleGrant(
  id: String = "grant-1",
  expiresAt: Date? = Date(timeIntervalSince1970: 1_000),
  transport: RhoVoiceTransport? = nil
) -> RhoVoiceSessionGrant {
  RhoVoiceSessionGrant(
    sessionID: id,
    transport: transport ?? .websocket(
      url: URL(string: "wss://rt.example/v1/realtime")!,
      token: "ephemeral",
      expiresAt: expiresAt
    )
  )
}

nonisolated private func dummyLifecycleSocket(
  url: URL,
  token _: String
) -> (URLSession, URLSessionWebSocketTask) {
  let session = URLSession(configuration: .ephemeral)
  // Deliberately not resumed: lifecycle tests never perform network I/O.
  return (session, session.webSocketTask(with: url))
}

nonisolated private func lifecycleSocket(
  handshake: @escaping RealtimeSocket.Handshake = { _, _, _ in }
) -> RealtimeSocket {
  RealtimeSocket(
    apiKey: "",
    config: lifecycleSessionConfig(),
    socketOpener: dummyLifecycleSocket,
    handshake: handshake
  )
}

@MainActor
@Suite(.serialized)
struct RealtimeSocketLifecycleTests {
  @Test func cancellationAfterGrantDuringHandshakeRetiresIt() async {
    let entered = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    defer {
      entered.continuation.finish()
      release.continuation.finish()
    }
    let ended = LockIsolated<[(String, String)]>([])
    var client = RhoVoiceClient.testValue
    client.createSession = { configuration, request in
      #expect(configuration == lifecycleConfiguration())
      #expect(request.target?.sessionID == "session-1")
      return lifecycleGrant()
    }
    client.endSession = { configuration, sessionID in
      ended.withValue { $0.append((configuration.token, sessionID)) }
      return true
    }

    await withDependencies {
      $0.rhoVoice = client
    } operation: {
      let opening = Task {
        try await lifecycleSocket(handshake: { _, _, _ in
          entered.continuation.yield(())
          var iterator = release.stream.makeAsyncIterator()
          await iterator.next()
        }).open()
      }
      var iterator = entered.stream.makeAsyncIterator()
      await iterator.next()
      opening.cancel()
      release.continuation.yield(())
      do {
        _ = try await opening.value
        Issue.record("A cancelled opening must not return a live connection")
      } catch is CancellationError {
      } catch {
        Issue.record("Expected cancellation, got \(error)")
      }
    }
    #expect(ended.value.map(\.0) == ["account-token"])
    #expect(ended.value.map(\.1) == ["grant-1"])
  }

  @Test func cancelledOpeningRetiresThroughAnUncancelledTransportAndRetriesHTTPFailure() async {
    let admitted = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    defer {
      admitted.continuation.finish()
      release.continuation.finish()
    }
    let endCalls = LockIsolated<[(Bool, Int)]>([])
    let client = RhoVoiceClient.makeLive { request in
      if request.url?.path() == "/v1/voice/session" {
        admitted.continuation.yield(())
        var iterator = release.stream.makeAsyncIterator()
        await iterator.next()
        let data = Data(#"{"session":{"id":"grant-cancelled"},"transport":{"type":"websocket","url":"wss://rt.example/v1/realtime","token":"ephemeral"}}"#.utf8)
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      }
      let count = endCalls.withValue { calls -> Int in
        calls.append((Task.isCancelled, 0))
        return calls.count
      }
      endCalls.withValue { $0[count - 1].1 = count == 1 ? 500 : 204 }
      return (Data(), HTTPURLResponse(
        url: request.url!, statusCode: count == 1 ? 500 : 204, httpVersion: nil, headerFields: nil
      )!)
    }

    await withDependencies {
      $0.rhoVoice = client
    } operation: {
      let opening = Task { try await lifecycleSocket().open() }
      var iterator = admitted.stream.makeAsyncIterator()
      await iterator.next()
      opening.cancel()
      release.continuation.yield(())
      do {
        _ = try await opening.value
        Issue.record("A cancelled opening must not return a live connection")
      } catch is CancellationError {
      } catch {
        Issue.record("Expected cancellation, got \(error)")
      }
    }
    #expect(endCalls.value.map(\.0) == [false, false])
    #expect(endCalls.value.map(\.1) == [500, 204])
  }

  @Test func unsupportedAndInsecureGrantsAreRetiredBeforeOpening() async {
    let transports: [RhoVoiceTransport] = [
      .liveKit(url: URL(string: "wss://livekit.example")!, token: "ephemeral", room: "room-1", expiresAt: nil),
      .websocket(url: URL(string: "ws://rt.example/insecure")!, token: "ephemeral", expiresAt: nil),
    ]
    for transport in transports {
      let ended = LockIsolated<[String]>([])
      var client = RhoVoiceClient.testValue
      client.createSession = { _, _ in lifecycleGrant(transport: transport) }
      client.endSession = { _, sessionID in ended.withValue { $0.append(sessionID) }; return true }
      await withDependencies {
        $0.rhoVoice = client
      } operation: {
        do {
          _ = try await lifecycleSocket().open()
          Issue.record("An unusable transport must not return a connection")
        } catch {
        }
      }
      #expect(ended.value == ["grant-1"])
    }
  }

  @Test func handshakeFailureRetiresTheAdmittedGrant() async {
    let ended = LockIsolated<[String]>([])
    var client = RhoVoiceClient.testValue
    client.createSession = { _, _ in lifecycleGrant() }
    client.endSession = { _, sessionID in ended.withValue { $0.append(sessionID) }; return true }
    await withDependencies {
      $0.rhoVoice = client
    } operation: {
      do {
        _ = try await lifecycleSocket(handshake: { _, _, _ in
          throw URLError(.cannotConnectToHost)
        }).open()
        Issue.record("A failed handshake must not return a connection")
      } catch {
      }
    }
    #expect(ended.value == ["grant-1"])
  }

  @Test func closeTwiceEndsOneGrantAndRetainsNegotiatedExpiry() async throws {
    let ended = LockIsolated<[String]>([])
    var client = RhoVoiceClient.testValue
    client.createSession = { _, _ in lifecycleGrant() }
    client.endSession = { _, sessionID in ended.withValue { $0.append(sessionID) }; return true }
    let connection = try await withDependencies {
      $0.rhoVoice = client
    } operation: {
      try await lifecycleSocket().open()
    }
    #expect(connection.expiresAt == Date(timeIntervalSince1970: 1_000))
    await connection.close()
    await connection.close()
    #expect(ended.value == ["grant-1"])
  }

  @Test func replacementSocketsKeepTheirOwnGrantAndPinnedAccount() async throws {
    let created = LockIsolated(0)
    let ended = LockIsolated<[(String, String)]>([])
    var client = RhoVoiceClient.testValue
    client.createSession = { configuration, _ in
      #expect(configuration == lifecycleConfiguration())
      let index = created.withValue { value -> Int in
        defer { value += 1 }
        return value
      }
      return lifecycleGrant(
        id: "grant-\(index + 1)",
        expiresAt: Date(timeIntervalSince1970: TimeInterval(1_000 + index))
      )
    }
    client.endSession = { configuration, sessionID in
      ended.withValue { $0.append((configuration.token, sessionID)) }
      return true
    }
    let connections = try await withDependencies {
      $0.rhoVoice = client
    } operation: {
      let first = try await lifecycleSocket().open()
      let replacement = try await lifecycleSocket().open()
      return (first, replacement)
    }
    #expect(connections.0.expiresAt == Date(timeIntervalSince1970: 1_000))
    #expect(connections.1.expiresAt == Date(timeIntervalSince1970: 1_001))
    await connections.0.close()
    await connections.1.close()
    #expect(ended.value.map(\.0) == ["account-token", "account-token"])
    #expect(ended.value.map(\.1) == ["grant-1", "grant-2"])
  }

  @Test func createdEventWithoutExpiryPreservesTheGrantExpiry() {
    let negotiated = Date(timeIntervalSince1970: 1_000)
    let connection = RealtimeConnection(
      events: .finished(), send: { _ in }, close: {}, expiresAt: negotiated
    )
    var socket = VoiceCallSocket<RealtimeConnection, Never>(
      id: 0, connection: connection, openedAt: .distantPast, seeded: false,
      expiresAt: connection.expiresAt
    )
    socket.noteSessionCreated(expiresAt: nil)
    #expect(socket.ready)
    #expect(socket.expiresAt == negotiated)
    let updated = Date(timeIntervalSince1970: 2_000)
    socket.noteSessionCreated(expiresAt: updated)
    #expect(socket.expiresAt == updated)
  }
}
