import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Settings › At Work Now: every saved computer's agents, how each computer is
/// doing, and the asking that keeps it current.
@MainActor
struct AtWorkNowTests {
  private let studio = OpenCodeServer(
    url: "http://10.0.0.4:4096", username: "opencode", password: "a", name: "Studio"
  )
  private let laptop = OpenCodeServer(
    url: "http://192.168.1.20:4096", username: "opencode", password: "b", name: "Laptop"
  )
  private let shed = OpenCodeServer(
    url: "http://10.0.0.9:4096", username: "opencode", password: "c", name: "Shed"
  )

  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  nonisolated private func session(
    _ id: String,
    title: String,
    directory: String = "/Users/me/house",
    parentID: String? = nil
  ) -> OpenCodeSession {
    OpenCodeSession(
      id: id, title: title, projectID: "proj", directory: directory,
      updatedAt: Date(timeIntervalSince1970: 0), parentID: parentID
    )
  }

  private func makeStore(
    current: OpenCodeServer?,
    saved: [OpenCodeServer] = [],
    clock: TestClock<Duration> = TestClock(),
    atWork: @escaping @Sendable (OpenCodeServer) async throws(OpenCodeClientError) -> OpenCodeAtWorkInfo,
    active: @escaping @Sendable (OpenCodeServer) async throws(OpenCodeClientError) -> Set<String> = { _ in [] },
    session: @escaping @Sendable (OpenCodeServer, String) async throws(OpenCodeClientError) -> OpenCodeSession = { _, _ throws(OpenCodeClientError) in
      throw OpenCodeClientError(message: "Unstubbed")
    }
  ) -> TestStoreOf<AtWorkNowFeature> {
    let fixedNow = now
    return TestStore(initialState: AtWorkNowFeature.State(current: current, saved: saved)) {
      AtWorkNowFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = .init { fixedNow }
      $0.openCodeClient.atWorkInfo = atWork
      $0.openCodeClient.activeSessionIDs = active
      $0.openCodeClient.atWorkSession = session
    }
  }

  @Test func healthComplete() async {
    let health = OpenCodeServerHealth(
      cpu: .init(cores: 16, busy: 0.42),
      memory: .init(total: 64_000_000_000, free: 18_000_000_000),
      disk: .init(total: 500_000_000_000, free: 212_000_000_000)
    )
    let store = makeStore(current: studio, atWork: { server in
      OpenCodeAtWorkInfo(server: server, health: health)
    })
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.asked)

    let computer = store.state.computers.first
    #expect(computer?.health == health)
    #expect(computer?.reach == .quiet)
    #expect(computer?.lastSeen == now)
    #expect(store.state.isLoading == false)
    #expect(AtWorkNowFeature.percentWords(0.42) == "42% busy")
    #expect(AtWorkNowFeature.freeFraction(health.memory) == 18.0 / 64.0)
    #expect(AtWorkNowFeature.spaceWords(health.memory).text.contains("of"))
    #expect(AtWorkNowFeature.spaceWords(health.memory).isLow == false)

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func healthWithoutBusy() async {
    let clock = TestClock<Duration>()
    let health = OpenCodeServerHealth(cpu: .init(cores: 16, busy: nil), memory: nil, disk: nil)
    let asks = LockIsolated(0)
    let store = makeStore(
      current: studio,
      clock: clock,
      atWork: { server in
        asks.withValue { $0 += 1 }
        return OpenCodeAtWorkInfo(server: server, health: health)
      }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.asked)
    #expect(asks.value == 1)
    #expect(store.state.computers.first?.health?.cpu?.busy == nil)

    await clock.advance(by: .seconds(2))
    await store.receive(\.askAgain)
    await store.receive(\.asked)
    #expect(asks.value == 2)

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func healthMissing() async {
    let store = makeStore(
      current: studio,
      atWork: { server in OpenCodeAtWorkInfo(server: server, health: nil) },
      active: { _ in ["ses_1"] },
      session: { _, id in self.session(id, title: "Fix the roof") }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.asked)
    await store.receive(\.sessionRead)

    let computer = store.state.computers.first
    #expect(computer?.health == nil)
    #expect(computer?.reach == .atWork)
    #expect(computer.map { AtWorkNowFeature.showsUpdateLine($0) } == true)
    #expect(computer?.chats == [AtWorkNowFeature.Chat(id: "ses_1", title: "Fix the roof", folder: "house", helpers: 0)])

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func healthWithUnknownFields() throws {
    let json = #"""
    {
      "version": "1.2.3",
      "pid": 42,
      "urls": ["http://10.0.0.4:4096"],
      "health": {
        "cpu": {"cores": 8, "busy": 0.5, "load": 1.2},
        "memory": {"total": 1000, "free": 500, "swap": 7},
        "disk": {"total": 2000, "free": 100, "mount": "/"},
        "gpu": {"name": "made up"},
        "askedAt": "now"
      },
      "anotherField": true
    }
    """#
    let payload = try JSONDecoder().decode(
      OpenCodeClient.ServerInfoPayload.self, from: Data(json.utf8)
    )
    #expect(payload.version == "1.2.3")
    #expect(payload.health?.health.cpu?.cores == 8)
    #expect(payload.health?.health.cpu?.busy == 0.5)
    #expect(payload.health?.health.memory?.free == 500)
    #expect(payload.health?.health.disk?.total == 2000)
  }

  @Test func oneComputerDeadAmongThree() async {
    let store = makeStore(
      current: studio,
      saved: [laptop, shed],
      atWork: { server throws(OpenCodeClientError) in
        if server.friendlyName == "Laptop" {
          throw OpenCodeClientError.unreachable(.timedOut)
        }
        return OpenCodeAtWorkInfo(server: server, health: nil)
      },
      active: { _ in ["ses_1"] },
      session: { _, id in self.session(id, title: "Fix the roof") }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    #expect(store.state.computers.allSatisfy { $0.isAsking })
    await store.receive(\.asked)
    await store.receive(\.asked)
    await store.receive(\.asked)

    #expect(store.state.computers.map(\.name) == ["Studio", "Laptop", "Shed"])
    let laptopBlock = store.state.computers.first { $0.name == "Laptop" }
    #expect(laptopBlock?.reach == .off)
    #expect(laptopBlock?.lastAskFailed == true)
    #expect(laptopBlock?.lastSeen == nil)
    #expect(store.state.computers.filter { $0.name != "Laptop" }.allSatisfy { $0.reach == .atWork })
    #expect(store.state.computers.filter { $0.name != "Laptop" }.allSatisfy { $0.lastSeen == now })

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func helperWithItsParent() async {
    let store = makeStore(
      current: studio,
      atWork: { server in OpenCodeAtWorkInfo(server: server, health: nil) },
      active: { _ in ["ses_root", "ses_child"] },
      session: { _, id in
        id == "ses_child"
          ? self.session(id, title: "Check the tiles", parentID: "ses_root")
          : self.session(id, title: "Fix the roof")
      }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.asked)
    await store.receive(\.sessionRead)
    await store.receive(\.sessionRead)

    #expect(store.state.computers.first?.chats == [
      AtWorkNowFeature.Chat(id: "ses_root", title: "Fix the roof", folder: "house", helpers: 1)
    ])
    #expect(AtWorkNowView.chatValue(store.state.computers[0].chats[0]) == "house, and 1 helper")

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func helperWithoutItsParent() async {
    let store = makeStore(
      current: studio,
      atWork: { server in OpenCodeAtWorkInfo(server: server, health: nil) },
      active: { _ in ["ses_child"] },
      session: { _, id in
        id == "ses_child"
          ? self.session(id, title: "Check the tiles", parentID: "ses_root")
          : self.session(id, title: "Fix the roof")
      }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.asked)
    await store.receive(\.sessionRead)
    await store.receive(\.sessionRead)

    #expect(store.state.computers.first?.chats == [
      AtWorkNowFeature.Chat(id: "ses_root", title: "Fix the roof", folder: "house", helpers: 1)
    ])

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func askingStopsWhenThePageGoes() async {
    let clock = TestClock<Duration>()
    let asks = LockIsolated(0)
    let store = makeStore(
      current: studio,
      clock: clock,
      atWork: { server in
        asks.withValue { $0 += 1 }
        return OpenCodeAtWorkInfo(server: server, health: nil)
      }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.asked)
    #expect(asks.value == 1)

    await store.send(.disappeared)
    #expect(store.state.isLoopRunning == false)
    await clock.advance(by: .seconds(10))
    #expect(asks.value == 1)

    await store.skipInFlightEffects(strict: false)
  }

  @Test func unreadableSessionWaitsForTheNextAsk() async {
    let reads = LockIsolated(0)
    let store = makeStore(
      current: studio,
      atWork: { server in OpenCodeAtWorkInfo(server: server, health: nil) },
      active: { _ in ["ses_gone"] },
      session: { _, _ throws(OpenCodeClientError) in
        reads.withValue { $0 += 1 }
        throw OpenCodeClientError(message: "Gone")
      }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.asked)
    await store.receive(\.sessionRead)
    #expect(store.state.computers.first?.reading.isEmpty == true)
    #expect(reads.value == 1)

    await store.send(.tick)
    await store.receive(\.asked)
    await store.receive(\.sessionRead)
    #expect(reads.value == 2)

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func neverTwoAsksAtOnce() async {
    let asks = LockIsolated(0)
    let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
    let store = makeStore(
      current: studio,
      atWork: { server in
        asks.withValue { $0 += 1 }
        for await _ in gate { break }
        return OpenCodeAtWorkInfo(server: server, health: nil)
      }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    #expect(store.state.computers.first?.isAsking == true)
    #expect(await eventually { asks.value == 1 })
    await store.send(.tick)
    #expect(asks.value == 1)

    gateContinuation.finish()
    await store.receive(\.asked)
    #expect(store.state.computers.first?.isAsking == false)

    await store.send(.tick)
    #expect(await eventually { asks.value == 2 })
    await store.receive(\.asked)

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func switchThenOpen() async {
    let store = makeStore(
      current: studio,
      saved: [laptop],
      atWork: { server in OpenCodeAtWorkInfo(server: server, health: nil) },
      active: { server in server.friendlyName == "Laptop" ? ["ses_2"] : [] },
      session: { _, id in self.session(id, title: "Check the tiles") }
    )
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    await store.receive(\.asked)
    await store.receive(\.asked)

    await store.send(.chatTapped(serverID: laptop.persistenceID, sessionID: "ses_2"))
    #expect(store.state.openRequest?.server.persistenceID == laptop.persistenceID)
    #expect(store.state.openRequest?.sessionID == "ses_2")

    await store.send(.openHandled)
    #expect(store.state.openRequest == nil)

    await store.send(.disappeared)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func memoryCountsAsItIsSold() {
    let space = OpenCodeServerHealth.Space(total: 64 << 30, free: 32 << 30)
    #expect(AtWorkNowFeature.spaceWords(space, memory: true).text == "32 GB of 64 GB free")
  }

  @Test func lowMemoryWord() {
    let low = OpenCodeServerHealth.Space(total: 64_000_000_000, free: 3_000_000_000)
    let plenty = OpenCodeServerHealth.Space(total: 64_000_000_000, free: 30_000_000_000)
    #expect(AtWorkNowFeature.spaceWords(low).isLow)
    #expect(AtWorkNowFeature.spaceWords(low).text.hasSuffix("free"))
    #expect(AtWorkNowFeature.spaceWords(plenty).isLow == false)
    #expect(AtWorkNowView.healthValue(AtWorkNowFeature.spaceWords(low).text, low: true).hasSuffix(", Low"))
    #expect(AtWorkNowView.healthValue(AtWorkNowFeature.spaceWords(plenty).text, low: false).contains("Low") == false)
  }

  @Test func order() {
    let state = AtWorkNowFeature.State(current: studio, saved: [shed, laptop])
    #expect(state.computers.map(\.name) == ["Studio", "Laptop", "Shed"])
    #expect(state.computers.first?.isCurrent == true)
    #expect(state.computers.dropFirst().allSatisfy { !$0.isCurrent })

    let withoutCurrent = AtWorkNowFeature.State(current: nil, saved: [shed, laptop])
    #expect(withoutCurrent.computers.map(\.name) == ["Laptop", "Shed"])
    #expect(withoutCurrent.isLoading == true)

    let none = AtWorkNowFeature.State(current: nil, saved: [])
    #expect(none.computers.isEmpty)
    #expect(none.isLoading == false)
  }

  @Test func lastSeenWords() {
    let seen = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(AtWorkNowFeature.relativeWords(since: seen, now: seen.addingTimeInterval(120)) == "2 min ago")
    #expect(AtWorkNowFeature.relativeWords(since: seen, now: seen.addingTimeInterval(30)) == "just now")
    #expect(AtWorkNowFeature.relativeWords(since: seen, now: seen.addingTimeInterval(3_600)) == "1 h ago")
  }
}
