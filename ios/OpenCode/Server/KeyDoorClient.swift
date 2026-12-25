import ComposableArchitecture
import Foundation
import Synchronization

/// Why the key door did nothing, each with its own next step for the person.
/// The key itself is never in here.
nonisolated enum KeyDoorError: Error, Equatable, Sendable {
  /// OpenRho on the computer predates the door.
  case unsupported
  /// Nobody opened it on the computer, its time is over, or another phone took the place.
  case closed
  /// Whoever answered is not the computer it claimed to be.
  case notThatComputer
  /// The computer doesn't have this phone on its list, or has a new key since.
  case notLetIn
  case keyGone
  case keyFormat
  /// The computer couldn't save it, or takes no key for this provider.
  case keyRefused
  /// The computer didn't answer.
  case request(OpenCodeClientError)

  /// `closed` is what the computer's plain "no" means at this step.
  init(_ error: OpenCodeClientError, closed: Self) {
    self = switch error.refusal {
    case "key_gone": .keyGone
    case "key_format": .keyFormat
    case "key_refused", "provider_unknown": .keyRefused
    case "phone_not_let_in", "ForbiddenError": closed
    case "machine_scope": .unsupported
    default: error.statusCode == 404 ? .unsupported : .request(error)
    }
  }
}

/// The key door over the network. The same contract as Android's `KeyDoorClient.kt`.
nonisolated struct KeyDoorClient: Sendable {
  struct Meeting: Equatable, Sendable {
    var opening: KeyDoor.Opening
    var digits: String
  }

  /// Shows the person six digits to type on the computer. Save nothing until `KeyDoor.Opening.typed` says so.
  var meet: @Sendable (_ server: OpenCodeServer, _ name: String) async throws(KeyDoorError) -> Meeting
  /// Lets this phone in with the code its own scanner read. Save the keys that come back.
  var scan: @Sendable (_ server: OpenCodeServer, _ code: KeyDoor.Scanned, _ name: String) async throws(KeyDoorError) -> KeyDoorKeys
  /// Adds a key or picks one, sealed with the saved keys.
  var send: @Sendable (_ server: OpenCodeServer, _ request: KeyDoor.Request) async throws(KeyDoorError) -> Void
  /// Right after the keys are saved: the computer then shows that this phone is in.
  var arrive: @Sendable (_ server: OpenCodeServer) async throws(KeyDoorError) -> Void
  /// The id this phone's notices have at that computer (`KeyDoor.pushID`); nil where it isn't let in, or no answer came.
  var pushID: @Sendable (_ server: OpenCodeServer) async -> String? = { _ in nil }
}

nonisolated extension KeyDoorClient: DependencyKey {
  static let liveValue = Self(
    meet: { server, name throws(KeyDoorError) in try await KeyDoorRequests.meet(server, name) },
    scan: { server, code, name throws(KeyDoorError) in try await KeyDoorRequests.scan(server, code, name) },
    send: { server, request throws(KeyDoorError) in try await KeyDoorRequests.send(server, request) },
    // The answer says the computer lists this phone, no more: through the relay it is no proof of which computer it
    // was. That was settled before, by the computer's proof or its four digits.
    arrive: { server throws(KeyDoorError) in
      try await KeyDoorRequests.send(server, .ask(method: "POST", address: "\(KeyDoorRequests.door)/send", body: Data()))
    },
    pushID: { await KeyDoorRequests.pushID($0) }
  )
  static var testValue: Self { liveValue }
}

nonisolated extension DependencyValues {
  var keyDoor: KeyDoorClient {
    get { self[KeyDoorClient.self] }
    set { self[KeyDoorClient.self] = newValue }
  }
}

nonisolated enum KeyDoorRequests {
  static let door = "/api/experimental/key-door"

  private static var savedKeys: KeyDoorKeys? {
    @SharedReader(.keyDoor) var keys
    return keys
  }

  static func meet(_ server: OpenCodeServer, _ name: String) async throws(KeyDoorError) -> KeyDoorClient.Meeting {
    guard var opening = KeyDoor.Opening(keys: savedKeys ?? .fresh(), name: name) else { throw .notLetIn }
    let commitment: KeyDoor.Commitment
    do throws(OpenCodeClientError) {
      commitment = try await OpenCodeClient.request(path: "\(door)/start", method: "POST", idempotency: .idempotent, server: server)
    } catch { throw KeyDoorError(error, closed: .closed) }
    guard let digits = opening.digits(commitment, try await offer(server, opening)) else { throw .notThatComputer }
    return KeyDoorClient.Meeting(opening: opening, digits: digits)
  }

  static func scan(_ server: OpenCodeServer, _ code: KeyDoor.Scanned, _ name: String) async throws(KeyDoorError) -> KeyDoorKeys {
    guard let opening = KeyDoor.Opening(keys: savedKeys ?? .fresh(), name: name, code: code) else { throw .notLetIn }
    guard let keys = opening.proven(by: try await offer(server, opening)) else { throw .notThatComputer }
    return keys
  }

  /// Taken once: never sent again when the answer is lost.
  private static func offer(_ server: OpenCodeServer, _ opening: KeyDoor.Opening) async throws(KeyDoorError) -> KeyDoor.Reveal {
    do throws(OpenCodeClientError) {
      return try await OpenCodeClient.request(
        path: "\(door)/offer", method: "POST", body: body(opening.hello), idempotency: .unsafe, server: server
      )
    } catch { throw KeyDoorError(error, closed: .closed) }
  }

  /// Asked anew each time: a computer with a new password has a new key.
  static func pushID(_ server: OpenCodeServer) async -> String? {
    guard let keys = savedKeys, let phone = keys.key, let known = try? await lock(server), keys.computers.contains(known.computerKey)
    else { return nil }
    return KeyDoor.pushID(phoneKey: KeyDoor.encode(phone.publicKey.rawRepresentation), computerKey: known.computerKey)
  }

  static func send(_ server: OpenCodeServer, _ request: KeyDoor.Request) async throws(KeyDoorError) {
    guard let keys = savedKeys else { throw .notLetIn }
    do throws(OpenCodeClientError) {
      // A lock from before OpenRho restarted no longer fits, so a sealed key always gets a new one.
      guard let box = KeyDoor.seal(keys, try await lock(server), request) else { throw OpenCodeClientError(message: "", refusal: "ForbiddenError") }
      _ = try await OpenCodeClient.perform(
        path: "\(door)/send", method: "POST", body: body(box), timeout: 30, idempotency: .unsafe, server: server
      )
    } catch { throw KeyDoorError(error, closed: .notLetIn) }
  }

  private static func body(_ value: some Encodable) throws(OpenCodeClientError) -> Data {
    do { return try JSONEncoder().encode(value) } catch { throw OpenCodeClientError(message: "Couldn’t encode the request.") }
  }

  /// What each computer said to seal to, for a short while.
  private static let locks = Mutex<[String: (lock: KeyDoor.Lock, read: ContinuousClock.Instant)]>([:])

  private static func lock(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> KeyDoor.Lock {
    let lock: KeyDoor.Lock = try await OpenCodeClient.request(path: "\(door)/lock", server: server)
    locks.withLock { $0[server.persistenceID] = (lock, .now) }
    return lock
  }

  private static func recentLock(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> KeyDoor.Lock {
    if let known = locks.withLock({ $0[server.persistenceID] }), known.read.duration(to: .now) < .seconds(120) { return known.lock }
    return try await lock(server)
  }

  /// What a signed-in computer answers from away only to a phone that was let
  /// in (OpenRho core/rho/remote-routes.ts).
  private static func needsProof(_ method: String, _ path: String) -> Bool {
    switch method {
    case "GET": ["/api/integration", "/api/skill", "/api/mcp", "/api/vcs/pull-request", "/api/vcs/pushed", "/api/experimental/automation"].contains(path)
    case "POST": path.wholeMatch(of: /\/api\/experimental\/(mcp\/[^\/]+\/(dis)?connect|skill\/[^\/]+\/turn|automation\/[^\/]+\/(pause|resume))/) != nil
    case "PUT": path.wholeMatch(of: /\/api\/experimental\/(push\/device\/[^\/]+|mcp\/[^\/]+\/may)/) != nil
    case "DELETE": path.wholeMatch(of: /\/api\/experimental\/(push\/device|automation)\/[^\/]+/) != nil
    default: false
    }
  }

  /// Sends a request with this phone's proof when it goes through the relay to
  /// one of those routes: each proof is for one exact request and works once.
  /// Refused, it is made again with a new lock: the computer may have restarted.
  static func provingPhone(
    _ server: OpenCodeServer, method: String, path: String, url: URL, body: Data?,
    send: (_ proof: String?) async throws(OpenCodeClientError) -> OpenCodeClient.MeasuredResponse
  ) async throws(OpenCodeClientError) -> OpenCodeClient.MeasuredResponse {
    let relayPath = server.relayPath
    guard !relayPath.isEmpty, needsProof(method, path), let keys = savedKeys else { return try await send(nil) }
    let address = url.path(percentEncoded: true).dropFirst(relayPath.count) + (url.query(percentEncoded: true).map { "?\($0)" } ?? "")
    let request = KeyDoor.Request.ask(method: method, address: String(address), body: body ?? Data())
    // Without a lock to be had the request itself says that the phone isn't let in.
    func proof(again: Bool) async throws(OpenCodeClientError) -> String? {
      do throws(OpenCodeClientError) {
        return try await KeyDoor.seal(keys, again ? lock(server) : recentLock(server), request)?.header
      } catch {
        if error.statusCode == 403 { return nil }
        throw error
      }
    }
    let first = try await proof(again: false)
    do throws(OpenCodeClientError) {
      return try await send(first)
    } catch {
      guard first != nil, error.isPhoneNotLetIn else { throw error }
      return try await send(proof(again: true))
    }
  }
}


/// The digits may be shown; the opening's keys never print.
extension KeyDoorClient.Meeting: CustomStringConvertible {
  var description: String { "Meeting(digits: \(digits.count))" }
}
