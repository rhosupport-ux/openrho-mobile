import Dependencies
import Foundation

/// A timer (the computer says "automation") that a session set: it writes to a session, or runs something, by itself.
nonisolated struct SessionTimer: Equatable, Decodable, Identifiable, Sendable {
  nonisolated struct Trigger: Equatable, Decodable, Sendable {
    var type: String
    /// "5 minutes", in the computer's own words.
    var every: String?
    var event: String?
  }

  var id: String
  var name: String
  var trigger: Trigger
  var status: String
  /// Milliseconds since 1970.
  var nextDueAt: Double?
  var lastOutcome: String?

  var isPaused: Bool { status == "paused" }
  var next: Date? { nextDueAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
  var lastRunFailed: Bool { lastOutcome == "failed" }
}

/// The timers a session set on its computer (`/api/experimental/automation`).
nonisolated struct SessionTimersClient: Sendable {
  /// Without the ones that are over. Nil when the computer has no timers, turned them off, or didn't answer.
  var list: @Sendable (_ server: OpenCodeServer, _ sessionID: String) async -> [SessionTimer]?
  var setPaused: @Sendable (_ server: OpenCodeServer, _ id: String, _ paused: Bool) async throws(OpenCodeClientError) -> Void
  var delete: @Sendable (_ server: OpenCodeServer, _ id: String) async throws(OpenCodeClientError) -> Void
}

nonisolated extension SessionTimersClient: DependencyKey {
  static let liveValue = Self(
    list: { await OpenCodeClient.requestTimers($0, sessionID: $1) },
    setPaused: { server, id, paused throws(OpenCodeClientError) in
      try await OpenCodeClient.requestSetTimerPaused(server, id: id, paused: paused)
    },
    delete: { server, id throws(OpenCodeClientError) in try await OpenCodeClient.requestDeleteTimer(server, id: id) }
  )
  static let testValue = Self(list: { _, _ in nil }, setPaused: { _, _, _ in }, delete: { _, _ in })
}

nonisolated extension DependencyValues {
  var sessionTimersClient: SessionTimersClient {
    get { self[SessionTimersClient.self] }
    set { self[SessionTimersClient.self] = newValue }
  }
}

extension OpenCodeClient {
  private nonisolated static let timers = "/api/experimental/automation"

  @concurrent
  static func requestTimers(_ server: OpenCodeServer, sessionID: String) async -> [SessionTimer]? {
    struct Answer: Decodable { var data: [SessionTimer] }
    do throws(OpenCodeClientError) {
      let answer: Answer = try await request(path: timers, query: [URLQueryItem(name: "sessionID", value: sessionID)], server: server)
      return answer.data.filter { $0.status != "done" }
    } catch {
      return nil
    }
  }

  @concurrent
  static func requestSetTimerPaused(_ server: OpenCodeServer, id: String, paused: Bool) async throws(OpenCodeClientError) {
    _ = try await perform(
      path: "\(timers)/\(pathComponent(id))/\(paused ? "pause" : "resume")", method: "POST", idempotency: .idempotent, server: server
    )
  }

  @concurrent
  static func requestDeleteTimer(_ server: OpenCodeServer, id: String) async throws(OpenCodeClientError) {
    _ = try await perform(path: "\(timers)/\(pathComponent(id))", method: "DELETE", server: server)
  }
}
