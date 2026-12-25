import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
struct SessionTimersTests {
  private let server = OpenCodeServer(url: "http://localhost:9", username: "", password: "")

  private nonisolated static func timer(_ id: String, status: String = "active") -> SessionTimer {
    SessionTimer(id: id, name: "Mail", trigger: .init(type: "every", every: "5 minutes"), status: status)
  }

  private func store(
    _ timers: [SessionTimer], now: [SessionTimer]?, sent: LockIsolated<[String]> = LockIsolated([]), refusal: OpenCodeClientError? = nil
  ) -> TestStoreOf<SessionSheetFeature> {
    var state = SessionSheetFeature.State(server: server, sessionID: "ses_1")
    state.timers = timers
    return TestStore(initialState: state) { SessionSheetFeature() } withDependencies: {
      $0.sessionTimersClient = SessionTimersClient(
        list: { _, sessionID in sent.withValue { $0.append("list \(sessionID)") }; return now },
        setPaused: { _, id, paused throws(OpenCodeClientError) in
          sent.withValue { $0.append("\(paused ? "pause" : "resume") \(id)") }
          if let refusal { throw refusal }
        },
        delete: { _, id throws(OpenCodeClientError) in sent.withValue { $0.append("delete \(id)") } }
      )
    }
  }

  @Test func theSheetAsksForItsOwnSessionsTimers() async {
    let sent = LockIsolated<[String]>([])
    let store = store([], now: [Self.timer("aut_1")], sent: sent)
    await store.send(.timersRequested)
    await store.receive(\.timersLoaded) { $0.timers = [Self.timer("aut_1")] }
    #expect(sent.value == ["list ses_1"])
  }

  @Test func aComputerThatDoesNotSayTakesNothingAway() async {
    let store = store([Self.timer("aut_1")], now: nil)
    await store.send(.timersRequested)
    await store.receive(\.timersLoaded)
  }

  @Test func pauseAndDeleteShowAtOnceAndThenWhatTheComputerHas() async {
    let sent = LockIsolated<[String]>([])
    let store = store([Self.timer("aut_1"), Self.timer("aut_2")], now: [Self.timer("aut_2")], sent: sent)
    await store.send(.timerPauseTapped(Self.timer("aut_1"))) { $0.timers[0].status = "paused" }
    await store.receive(\.timersLoaded) { $0.timers = [Self.timer("aut_2")] }
    await store.send(.timerDeleteTapped(Self.timer("aut_2"))) { $0.timers = [] }
    await store.receive(\.timersLoaded) { $0.timers = [Self.timer("aut_2")] }
    #expect(sent.value == ["pause aut_1", "list ses_1", "delete aut_2", "list ses_1"])
  }

  @Test func aRefusedChangeIsSaidAndUndone() async {
    let store = store([Self.timer("aut_1")], now: [Self.timer("aut_1")], refusal: OpenCodeClientError(message: "Off"))
    await store.send(.timerPauseTapped(Self.timer("aut_1"))) { $0.timers[0].status = "paused" }
    await store.receive(\.timerFailed) { $0.failure = .init(title: "Couldn’t Change the Timer", message: "Off") }
    await store.receive(\.timersLoaded) { $0.timers = [Self.timer("aut_1")] }
  }

  @Test func theComputersAnswerIsReadAndSaidPlainly() throws {
    let wire = #"{"id":"aut_1","name":"Mail","projectID":"p","directory":"/w","trigger":{"type":"every","every":"5 minutes"},"tz":"UTC","action":{"type":"shell","command":"ls"},"status":"active","nextDueAt":1798128000000,"runCount":3,"lastOutcome":"failed","time":{"created":1,"updated":2}}"#
    var timer = try JSONDecoder().decode(SessionTimer.self, from: Data(wire.utf8))
    let next = Date(timeIntervalSince1970: 1_798_128_000)
    #expect(timer.next == next && timer.lastRunFailed)
    #expect(timer.line(now: next) == "Every 5 minutes · Next: \(next.formatted(.dateTime.hour().minute()))")
    timer.status = "paused"
    #expect(timer.line(now: next) == "Paused")
    timer.status = "active"
    timer.trigger = .init(type: "event", event: "new mail")
    #expect(timer.line(now: next) == "Waits for new mail")
  }
}
