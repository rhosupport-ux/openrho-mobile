import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// The page of all terminals. The same as Android's TerminalsFeatureTests.kt.
@MainActor
struct TerminalsFeatureTests {
  private let studio = OpenCodeServer(url: "http://studio.invalid:4096", username: "u", password: "a", name: "Studio")
  private let laptop = OpenCodeServer(url: "http://laptop.invalid:4096", username: "u", password: "b", name: "Laptop")
  private let named = Terminal(key: "tmux:a", name: "claude-a", tmux: .init(session: "claude-a", window: "main", index: 0))
  private let window = Terminal(key: "tmux:b", tmux: .init(session: "work", window: "logs", index: 2))
  private let running = Terminal(key: "pty:c", id: "pty_c", title: "zsh")

  private let now = LockIsolated(Date(timeIntervalSince1970: 1_800_000_000))
  private let asked = LockIsolated(0)
  private let answer = LockIsolated(PhoneLock.Answer.opened)
  private let opened = LockIsolated<[TerminalOpening]>([])
  private let reads = LockIsolated(0)
  private let lists = LockIsolated<[String: Result<[Terminal], OpenCodeClientError>]>([:])

  private func store(_ saved: OpenCodeServer..., clock: any Clock<Duration> = TestClock()) -> TestStoreOf<TerminalsFeature> {
    let store = TestStore(initialState: TerminalsFeature.State(current: studio, saved: [studio] + saved)) {
      TerminalsFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.date = DateGenerator { [now] in now.value }
      $0.phoneLock.open = { [asked, answer] _ in
        asked.withValue { $0 += 1 }
        return answer.value
      }
      $0.terminalsClient.list = { [reads, lists, all = [named, window, running]] server throws(OpenCodeClientError) in
        reads.withValue { $0 += 1 }
        return TerminalList(tmux: "ready", terminals: try (lists.value[server.persistenceID] ?? .success(all)).get())
      }
      $0.terminalsClient.open = { [opened, named] _, opening throws(OpenCodeClientError) in
        opened.withValue { $0.append(opening) }
        if opening.tmux != nil { throw Self.failure(409, "tmux_missing") }
        var terminal = named
        terminal.id = "pty_a"
        return terminal
      }
    }
    store.exhaustivity = .off
    return store
  }

  private nonisolated static func failure(_ status: Int, _ refusal: String? = nil) -> OpenCodeClientError {
    var error = OpenCodeClientError(message: "")
    error.statusCode = status
    error.refusal = refusal
    return error
  }

  private func id(_ server: OpenCodeServer, _ terminal: Terminal) -> String { TerminalsFeature.Tile(server: server, terminal: terminal).id }

  @Test func nothingIsAskedOfAComputerBeforeThePhoneIsUnlocked() async {
    answer.setValue(.stayedShut)
    let store = store()
    await store.send(.task)
    await store.receive(\.lockAnswered)
    #expect(store.state.lock == .shut)
    answer.setValue(.noLock)
    await store.send(.unlockTapped)
    await store.receive(\.lockAnswered)
    #expect(store.state.lock == .noLock)
    #expect(reads.value == 0)
    await store.finish()
  }

  @Test func theLockIsAskedOnceAnHour() async {
    let store = store()
    await store.send(.task)
    await store.receive(\.listed)
    await store.send(.sceneChanged(isActive: false))
    now.withValue { $0 += 3_500 }
    await store.send(.sceneChanged(isActive: true))
    #expect(asked.value == 1)
    await store.send(.tileTapped(id(studio, running)))
    await store.send(.sceneChanged(isActive: false))
    now.withValue { $0 += 200 }
    await store.send(.sceneChanged(isActive: true))
    // The open shell is not shown behind the question.
    #expect(store.state.shell == nil)
    await store.receive(\.lockAnswered)
    #expect(asked.value == 2)
    await store.send(.disappeared)
    await store.finish()
  }

  @Test(arguments: [401: TerminalsFeature.Reach.signInFailed, 403: .notAllowed, 404: .unsupported, 500: .off])
  func eachComputerSaysWhyItShowsNothing(status: Int, reach: TerminalsFeature.Reach) async {
    lists.setValue([laptop.persistenceID: .failure(Self.failure(status))])
    let store = store(laptop)
    await store.send(.task)
    await store.receive(\.listed)
    await store.receive(\.listed)
    #expect(store.state.computers.map(\.reach) == [.here, reach])
    await store.send(.disappeared)
    await store.finish()
  }

  @Test func theQuestionCanBeTurnedOffByWhoPassedIt() async {
    answer.setValue(.stayedShut)
    let shut = store()
    await shut.send(.task)
    await shut.receive(\.lockAnswered)
    await shut.send(.asksForLockChanged(false))
    #expect(shut.state.asksForLock)
    await shut.finish()

    answer.setValue(.opened)
    let store = store()
    await store.send(.task)
    await store.receive(\.listed)
    await store.send(.asksForLockChanged(false))
    #expect(!store.state.asksForLock)
    await store.send(.sceneChanged(isActive: false))
    now.withValue { $0 += 7_200 }
    await store.send(.sceneChanged(isActive: true))
    #expect(asked.value == 2)
    #expect(store.state.lock == .open)
    await store.send(.disappeared)
    await store.finish()
  }

  @Test func tilesStayWhenOneAnswerIsLost() async {
    let clock = TestClock()
    let store = store(clock: clock)
    await store.send(.task)
    await store.receive(\.listed)
    lists.setValue([studio.persistenceID: .failure(Self.failure(503))])
    await clock.advance(by: .seconds(3))
    await store.receive(\.listed)
    #expect(store.state.computers[0].reach == .off)
    #expect(store.state.computers[0].terminals.count == 3)
    await store.send(.disappeared)
    await store.finish()
  }

  @Test func aTapOpensByNameElseByWindowElseAsItStands() async {
    let store = store()
    await store.send(.task)
    await store.receive(\.listed)
    await store.send(.tileTapped(id(studio, named)))
    await store.receive(\.opened)
    #expect(store.state.shell?.terminal.id == "pty_a")
    await store.send(.shellClosed)
    await store.send(.tileTapped(id(studio, window)))
    await store.receive(\.openFailed)
    #expect(store.state.shell == nil)
    #expect(store.state.trouble == "tmux isn’t installed on this computer, so this one can’t open.")
    await store.send(.tileTapped(id(studio, running)))
    #expect(store.state.shell?.terminal.id == "pty_c")
    #expect(opened.value == [TerminalOpening(name: "claude-a"), TerminalOpening(tmux: .init(session: "work", window: "2"))])
    await store.send(.disappeared)
    await store.finish()
  }

  @Test func oneFromANotificationOpensAsSoonAsItsComputerHasListedIt() async {
    answer.setValue(.stayedShut)
    let store = store(laptop)
    let wanted = TerminalsDoor.Wanted(server: SessionDirectory.serverKey(for: laptop.persistenceID), key: "tmux:a")
    await store.send(.wantedFromOutside(wanted))
    await store.send(.task)
    await store.receive(\.lockAnswered)
    // Never past the lock.
    #expect(store.state.shell == nil)
    #expect(opened.value.isEmpty)

    answer.setValue(.opened)
    await store.send(.unlockTapped)
    await store.receive(\.opened)
    #expect(store.state.shell?.id == "\(laptop.persistenceID) tmux:a")
    #expect(store.state.wanted == nil)
    #expect(opened.value.count == 1)
    await store.send(.disappeared)
    await store.finish()
  }

  @Test func oneThatIsGoneSaysSo() async {
    let store = store()
    await store.send(.wantedFromOutside(.init(server: SessionDirectory.serverKey(for: studio.persistenceID), key: "tmux:old")))
    await store.send(.task)
    await store.receive(\.listed)
    #expect(store.state.trouble == "This terminal is gone.")
    #expect(store.state.shell == nil)
    await store.send(.troubleSeen)
    await store.send(.wantedFromOutside(.init(server: "a computer taken away", key: "tmux:a")))
    #expect(store.state.trouble == "This terminal is gone.")
    await store.send(.disappeared)
    await store.finish()
  }

  /// The Shortcuts app asks while the page is shut, and an icon stays when its terminal is not open just now.
  @Test func theShortcutsAppKnowsTheTerminalsByName() async throws {
    let store = store()
    await store.send(.task)
    await store.receive(\.listed)
    await store.send(.disappeared)
    await store.finish()
    let entities = try await TerminalQuery().suggestedEntities()
    let entity = try #require(entities.first { $0.name == "claude-a" })
    #expect(entity.action?.destination == .terminal(server: SessionDirectory.serverKey(for: studio.persistenceID), key: "tmux:a"))
    let later = try await TerminalQuery().entities(for: ["0123456789ab:tmux:gone"])
    #expect(later.first?.action?.destination == .terminal(server: "0123456789ab", key: "tmux:gone"))
  }

  @Test func aSwipeGoesRoundAllOfThem() async {
    var other = running
    other.key = "pty:d"
    other.id = "pty_d"
    let second = other
    lists.setValue([studio.persistenceID: .success([running, second])])
    let store = store()
    await store.send(.task)
    await store.receive(\.listed)
    await store.send(.tileTapped(id(studio, running)))
    for (step, shown) in [(1, "pty_d"), (1, "pty_c"), (-1, "pty_d")] {
      await store.send(.swiped(step))
      #expect(store.state.shell?.terminal.id == shown)
    }
    await store.send(.disappeared)
    await store.finish()
  }

  private nonisolated static func atTheDoor(_ refusal: String, _ said: String) -> Result<[Terminal], OpenCodeClientError> {
    .failure(OpenCodeClientError(message: said, statusCode: 403, refusal: refusal))
  }

  @Test func aNewMachineWaitsForAYesToItsFingerprintAndThenForItsKey() async throws {
    let machine = try #require(OwnMachine(name: "Shop", address: "shop", user: "me"))
    @Shared(.ownMachines) var machines
    let clock = TestClock()
    let store = store(clock: clock)
    lists.setValue([machine.id: Self.atTheDoor(SshTerminals.Refusal.newServer, "SHA256:one")])
    await store.send(.task)
    await store.receive(\.listed)
    await store.send(.machineAdded(machine, nil))
    await store.receive { $0[case: \.listed]?.computerID == machine.id }
    #expect(store.state.computers.last?.reach == .newServer)
    #expect(store.state.computers.last?.detail == "SHA256:one")
    await store.send(.machineTrusted(computerID: machine.id, fingerprint: "SHA256:other"))
    #expect(machines.map(\.trusted) == [nil])

    lists.setValue([machine.id: Self.atTheDoor(SshTerminals.Refusal.keyNotThere, "ecdsa-sha2-nistp256 AAAA openrho-iphone")])
    await store.send(.machineTrusted(computerID: machine.id, fingerprint: "SHA256:one"))
    #expect(machines.map(\.trusted) == ["SHA256:one"])
    await store.receive { $0[case: \.listed]?.computerID == machine.id }
    #expect(store.state.computers.last?.reach == .keyNotThere)

    lists.setValue([:])
    await store.send(.askAgainTapped(computerID: machine.id))
    await store.receive { $0[case: \.listed]?.computerID == machine.id }
    #expect(store.state.computers.last?.reach == .here)
    await store.send(.machineRemoved(computerID: machine.id))
    #expect(machines.isEmpty)
    #expect(store.state.computers.count == 1)
    await store.send(.disappeared)
    await store.finish()
  }

  /// RHOBEAR's cloud as far as these tests ask it: one bought server, and what it says to this iPhone's key.
  private func cloud(asked: LockIsolated<[String]>, letsIn: LockIsolated<(Int, String)>) -> RhobearAccountClient {
    RhobearAccountClient { request in
      let method = request.httpMethod ?? ""
      asked.withValue { $0.append(method) }
      let bought =
        #"{"keys":[],"servers":[{"id":"s1","name":"Shop server","host":"192.0.2.7","port":22,"user":"space","hostKeys":["SHA256:one","SHA256:two"]}]}"#
      let (status, body) = method == "GET" ? (200, bought) : letsIn.value
      return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
  }

  @Test func aBoughtServerStandsThereAndLetsThePhoneInByItself() async throws {
    @Shared(.rhobearAccount) var account
    $account.withLock { $0 = RhobearAccount(token: "t") }
    @Shared(.ownMachines) var machines
    let shop = try #require(OwnMachine(name: "", address: "192.0.2.7", user: "space")).id
    lists.setValue([shop: Self.atTheDoor(SshTerminals.Refusal.keyNotThere, "ecdsa-sha2-nistp256 AAAA openrho-iphone")])
    let clock = TestClock()
    let asked = LockIsolated<[String]>([])
    let store = store(clock: clock)
    store.dependencies.rhobearAccount = cloud(asked: asked, letsIn: LockIsolated((201, #"{"id":"k","servers":[{"id":"s1","keys":"on_server"}]}"#)))
    await store.send(.task)
    await store.receive(\.serversRead)
    #expect(machines.map(\.fingerprints) == [["SHA256:one", "SHA256:two"]])
    #expect(store.state.computers.last?.server.displayName == "Shop server")
    await store.receive { $0[case: \.listed]?.computerID == shop }
    #expect(store.state.computers.last?.reach == .lettingIn)
    await clock.advance(by: .seconds(1))
    lists.setValue([:])
    await clock.advance(by: .seconds(4))
    await store.receive(\.letIn)
    #expect(store.state.computers.last?.reach == .here)
    #expect(asked.value == ["GET", "POST"])
    $account.withLock { $0 = nil }
    await store.send(.disappeared)
    await store.send(.task)
    #expect(store.state.computers.map(\.server.displayName) == ["Studio"], "it goes with the account")
    #expect(machines.isEmpty)
    await store.send(.disappeared)
    await store.finish()
  }

  @Test func aBoughtServerThatStaysShutSaysSo() async throws {
    @Shared(.rhobearAccount) var account
    $account.withLock { $0 = RhobearAccount(token: "t") }
    let own = try #require(OwnMachine(name: "Mine", address: "mine", user: "me"))
    @Shared(.ownMachines) var machines
    $machines.withLock { $0 = [own] }
    let shop = try #require(OwnMachine(name: "", address: "192.0.2.7", user: "space")).id
    lists.setValue([shop: Self.atTheDoor(SshTerminals.Refusal.keyNotThere, "a key")])
    let clock = TestClock()
    let letsIn = LockIsolated((409, #"{"error":"too_many_ssh_keys"}"#))
    let store = store(clock: clock)
    store.dependencies.rhobearAccount = cloud(asked: LockIsolated([]), letsIn: letsIn)
    await store.send(.task)
    await store.receive(\.letInFailed)
    #expect(store.state.computers.last?.reach == .tooManyKeys)
    for (keys, reach) in [("offline", TerminalsFeature.Reach.notLetIn), ("not_supported", .serverTooOld)] {
      letsIn.setValue((201, #"{"servers":[{"id":"s1","keys":"\#(keys)"}]}"#))
      await store.send(.askAgainTapped(computerID: shop))
      await store.receive(\.letInFailed)
      #expect(store.state.computers.last?.reach == reach)
    }
    letsIn.setValue((409, #"{"error":"ssh_key_exists"}"#))
    await store.send(.askAgainTapped(computerID: shop))
    await store.receive { $0[case: \.listed]?.computerID == shop }
    for _ in 0..<5 { await clock.advance(by: .seconds(30)) }
    await store.receive(\.letIn)
    #expect(store.state.computers.last?.reach == .notLetIn)
    #expect(machines.filter { $0.boughtID == nil } == [own], "the person's own machine stays")
    await store.send(.disappeared)
    await store.finish()
  }

  @Test func thereIsNoWayPastAChangedMachine() async throws {
    var known = try #require(OwnMachine(name: "Shop", address: "shop", user: "me"))
    known.trusted = "SHA256:one"
    let machine = known
    @Shared(.ownMachines) var machines
    @Shared(.givenKeys) var givenKeys
    let store = store()
    lists.setValue([machine.id: Self.atTheDoor(SshTerminals.Refusal.changedServer, "SHA256:two")])
    await store.send(.task)
    await store.receive(\.listed)
    await store.send(.machineAdded(machine, BroughtKey(text: "a key")))
    #expect(givenKeys == [machine.id: "a key"])
    await store.receive { $0[case: \.listed]?.computerID == machine.id }
    #expect(store.state.computers.last?.reach == .changedServer)
    await store.send(.machineTrusted(computerID: machine.id, fingerprint: "SHA256:two"))
    #expect(machines.map(\.trusted) == ["SHA256:one"])
    await store.send(.machineRemoved(computerID: machine.id))
    #expect(givenKeys.isEmpty, "the key goes with its computer")
    await store.send(.disappeared)
    await store.finish()
  }
}
