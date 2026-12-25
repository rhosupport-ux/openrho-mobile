import ComposableArchitecture
import CryptoKit
import Foundation
import Testing
@testable import OpenCode

/// “Let This Phone Add Keys”, step by step. What goes over the wire is
/// `KeyDoorWireTests`' subject.
@MainActor
struct KeyDoorFeatureTests {
  private let server = OpenCodeServer(
    url: "https://relay.test/v1/machines/m1/c", username: "", password: "", name: "Studio"
  )

  private static let computerKey = KeyDoor.encode(
    Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
  )

  private var link: String {
    "openrho://door?k=\(Self.computerKey)&s=\(KeyDoor.random32())"
  }

  private nonisolated static var savedKeys: KeyDoorKeys? {
    @SharedReader(.keyDoor) var keys
    return keys
  }

  private func resetKeys() {
    @Shared(.keyDoor) var keys
    $keys.withLock { $0 = nil }
  }

  private func client(
    meet: @escaping @Sendable (OpenCodeServer, String) async throws(KeyDoorError) -> KeyDoorClient.Meeting = { _, _ throws(KeyDoorError) in
      throw .closed
    },
    scan: @escaping @Sendable (OpenCodeServer, KeyDoor.Scanned, String) async throws(KeyDoorError) -> KeyDoorKeys = {
      _, _, _ throws(KeyDoorError) in throw .closed
    },
    arrive: @escaping @Sendable (OpenCodeServer) async throws(KeyDoorError) -> Void = { _ in }
  ) -> KeyDoorClient {
    KeyDoorClient(meet: meet, scan: scan, send: { _, _ in }, arrive: arrive)
  }

  private func makeStore(_ client: KeyDoorClient, _ state: KeyDoorFeature.State? = nil) -> TestStoreOf<KeyDoorFeature> {
    TestStore(initialState: state ?? KeyDoorFeature.State(server: server)) {
      KeyDoorFeature()
    } withDependencies: {
      $0.keyDoor = client
    }
  }

  private func meeting(phone: KeyDoorKeys) throws -> (meeting: KeyDoorClient.Meeting, answer: String, wrong: String) {
    let computer = Self.computerKey
    let nonce = KeyDoor.random32()
    var opening = try #require(KeyDoor.Opening(keys: phone, name: "Phone"))
    let reveal = KeyDoor.Reveal(computerKey: computer, computerNonce: nonce)
    let commitment = try #require(KeyDoor.commit(computer, nonce))
    let six = opening.digits(.init(commitment: commitment), reveal)
    let digits = try #require(six)
    let answer = try #require(KeyDoor.answer(reveal, opening.hello))
    let wrong = answer == "0000" ? "0001" : "0000"
    return (KeyDoorClient.Meeting(opening: opening, digits: digits), answer, wrong)
  }

  @Test func aScanSavesTheKeysThenWaitsForTheComputersOwnAnswer() async {
    resetKeys()
    defer { resetKeys() }
    var keys = KeyDoorKeys.fresh()
    keys.computers = [Self.computerKey]
    let savedWhenItArrived = LockIsolated<KeyDoorKeys?>(nil)
    let store = makeStore(client(
      scan: { [keys] _, _, _ in keys },
      arrive: { _ in savedWhenItArrived.setValue(Self.savedKeys) }
    ))

    await store.send(.codeRead(link)) {
      $0.step = .connecting(done: 0)
    }
    await store.receive(.proven(keys)) {
      $0.step = .connecting(done: 1)
      $0.isIn = true
      $0.celebration = .big
    }
    await store.receive(.arrived) {
      $0.step = .connected
    }
    await store.finish()
    #expect(savedWhenItArrived.value == keys)
    #expect(Self.savedKeys == keys)
  }

  @Test func aSecondComputerIsASmallerMoment() async {
    resetKeys()
    defer { resetKeys() }
    var first = KeyDoorKeys.fresh()
    first.computers = [KeyDoor.random32()]
    @Shared(.keyDoor) var saved
    $saved.withLock { $0 = first }
    var both = first
    both.computers.append(Self.computerKey)
    let store = makeStore(client(scan: { [both] _, _, _ in both }))

    await store.send(.codeRead(link)) { $0.step = .connecting(done: 0) }
    await store.receive(.proven(both)) {
      $0.step = .connecting(done: 1)
      $0.isIn = true
    }
    await store.receive(.arrived) { $0.step = .connected }
    await store.finish()
    #expect(Self.savedKeys == both)
  }

  @Test func anotherCodeSavesNothing() async {
    resetKeys()
    defer { resetKeys() }
    let store = makeStore(client())
    await store.send(.codeRead("https://example.com")) {
      $0.step = .failed(.otherCode)
    }
    await store.finish()
    #expect(Self.savedKeys == nil)
  }

  @Test func aComputerThatIsTooOldSaysSo() async {
    resetKeys()
    defer { resetKeys() }
    let store = makeStore(client(scan: { _, _, _ throws(KeyDoorError) in throw .unsupported }))
    await store.send(.codeRead(link)) { $0.step = .connecting(done: 0) }
    await store.receive(.refused(.unsupported)) { $0.step = .failed(.unsupported) }
    await store.finish()
  }

  @Test func aComputerThatDoesNotAnswerSaysSo() async {
    resetKeys()
    defer { resetKeys() }
    let store = makeStore(client(scan: { _, _, _ throws(KeyDoorError) in
      throw .request(OpenCodeClientError.unreachable(.timedOut))
    }))
    await store.send(.codeRead(link)) { $0.step = .connecting(done: 0) }
    await store.receive(.refused(.unreachable)) { $0.step = .failed(.unreachable) }
    await store.finish()
  }

  @Test func anAnswerThatNeverComesIsAskedForAgainWithoutANewScan() async {
    resetKeys()
    defer { resetKeys() }
    var keys = KeyDoorKeys.fresh()
    keys.computers = [Self.computerKey]
    let arrivals = LockIsolated(0)
    let store = makeStore(client(
      scan: { [keys] _, _, _ in keys },
      arrive: { _ throws(KeyDoorError) in
        if arrivals.withValue({ $0 += 1; return $0 }) == 1 {
          throw .request(OpenCodeClientError.unreachable(.timedOut))
        }
      }
    ))

    await store.send(.codeRead(link)) { $0.step = .connecting(done: 0) }
    await store.receive(.proven(keys)) {
      $0.step = .connecting(done: 1)
      $0.isIn = true
      $0.celebration = .big
    }
    await store.receive(.refused(.unreachable)) { $0.step = .failed(.unreachable) }
    await store.send(.retryTapped) {
      $0.step = .connecting(done: 1)
      $0.attempt = 1
    }
    await store.receive(.arrived) { $0.step = .connected }
    await store.finish()
  }

  @Test func aComputerThatDoesNotListThePhoneStartsOver() async {
    resetKeys()
    defer { resetKeys() }
    var keys = KeyDoorKeys.fresh()
    keys.computers = [Self.computerKey]
    let store = makeStore(client(
      scan: { [keys] _, _, _ in keys },
      arrive: { _ throws(KeyDoorError) in throw .notLetIn }
    ))

    await store.send(.codeRead(link)) { $0.step = .connecting(done: 0) }
    await store.receive(.proven(keys)) {
      $0.step = .connecting(done: 1)
      $0.isIn = true
      $0.celebration = .big
    }
    await store.receive(.refused(.closed)) { $0.step = .failed(.closed) }
    await store.send(.retryTapped) {
      $0.step = .scan
      $0.isIn = false
      $0.attempt = 1
    }
    await store.finish()
  }

  @Test func withoutACameraTheComputersFourDigitsDecide() async throws {
    resetKeys()
    defer { resetKeys() }
    let phone = KeyDoorKeys.fresh()
    let computer = try meeting(phone: phone)
    let store = makeStore(client(meet: { _, _ in computer.meeting }))

    await store.send(.noCameraTapped) { $0.step = .meeting }
    await store.receive(.met(computer.meeting)) {
      $0.step = .digits(KeyDoorFeature.Digits(digits: computer.meeting.digits))
    }
    await store.send(.answerTyped("12"))
    await store.send(.answerTyped(computer.wrong)) {
      $0.step = .digits(KeyDoorFeature.Digits(digits: computer.meeting.digits, left: 2))
    }
    #expect(Self.savedKeys == nil, "nothing is saved before the right four")
    await store.send(.answerTyped(computer.answer)) {
      $0.step = .connecting(done: 1)
      $0.isIn = true
      $0.celebration = .big
    }
    await store.receive(.arrived) { $0.step = .connected }
    await store.finish()
    #expect(Self.savedKeys?.computers == [Self.computerKey])
  }

  @Test func threeWrongTriesEndItAndSaveNothing() async throws {
    resetKeys()
    defer { resetKeys() }
    let phone = KeyDoorKeys.fresh()
    let computer = try meeting(phone: phone)
    let store = makeStore(client(meet: { _, _ in computer.meeting }))

    await store.send(.noCameraTapped) { $0.step = .meeting }
    let digits = KeyDoorFeature.Digits(digits: computer.meeting.digits)
    await store.receive(.met(computer.meeting)) { $0.step = .digits(digits) }
    await store.send(.answerTyped(computer.wrong)) { $0.step = .digits(digits.with(left: 2)) }
    await store.send(.answerTyped(computer.wrong)) { $0.step = .digits(digits.with(left: 1)) }
    await store.send(.answerTyped(computer.wrong)) { $0.step = .failed(.wrongDigits) }
    await store.send(.answerTyped(computer.answer))
    await store.finish()
    #expect(Self.savedKeys == nil)
  }

  @Test func scanInsteadDropsAMeetingThatIsStillOnItsWay() async {
    resetKeys()
    defer { resetKeys() }
    var state = KeyDoorFeature.State(server: server)
    state.step = .meeting
    let store = makeStore(client(), state)
    await store.send(.scanInsteadTapped) { $0.step = .scan }
    await store.finish()
  }

  @Test func scanInsteadLeavesTheDigitsToo() async throws {
    let computer = try meeting(phone: KeyDoorKeys.fresh())
    let store = makeStore(client(meet: { _, _ in computer.meeting }))
    await store.send(.noCameraTapped) { $0.step = .meeting }
    await store.receive(.met(computer.meeting)) {
      $0.step = .digits(KeyDoorFeature.Digits(digits: computer.meeting.digits))
    }
    await store.send(.scanInsteadTapped) { $0.step = .scan }
    await store.finish()
  }

  /// The page builds its body anew for each action; the meeting must outlive that.
  @Test func theDigitsWorkInsideTheKeysPage() async throws {
    resetKeys()
    defer { resetKeys() }
    let computer = try meeting(phone: KeyDoorKeys.fresh())
    var state = KeysFeature.State(server: server)
    state.needsDoor = true
    state.door = KeyDoorFeature.State(server: server)
    let store = TestStore(initialState: state) {
      KeysFeature()
    } withDependencies: {
      $0.keyDoor = client(meet: { _, _ in computer.meeting })
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.door(.presented(.noCameraTapped)))
    await store.receive(.door(.presented(.met(computer.meeting))))
    await store.send(.door(.presented(.answerTyped(computer.answer))))
    await store.receive(.door(.presented(.arrived)))
    #expect(store.state.door?.step == .connected)
    #expect(Self.savedKeys?.computers == [Self.computerKey])
  }

  @Test func theLinkAndTheKeysStayOutOfTheState() async throws {
    resetKeys()
    defer { resetKeys() }
    let phone = KeyDoorKeys.fresh()
    let computer = try meeting(phone: phone)
    let store = makeStore(client(scan: { _, _, _ throws(KeyDoorError) in throw .closed }))
    let code = link

    await store.send(.codeRead(code)) { $0.step = .connecting(done: 0) }
    let described = String(reflecting: store.state) + String(describing: store.state)
    #expect(!described.contains(code))
    #expect(!described.contains("openrho://door"))
    await store.receive(.refused(.closed)) { $0.step = .failed(.closed) }

    var meetingState = KeyDoorFeature.State(server: server)
    meetingState.step = .meeting
    let meetingStore = makeStore(client(), meetingState)
    await meetingStore.send(.met(computer.meeting)) {
      $0.step = .digits(KeyDoorFeature.Digits(digits: computer.meeting.digits))
    }
    let afterMeeting = String(reflecting: meetingStore.state) + String(describing: meetingStore.state)
    #expect(!afterMeeting.contains(Self.computerKey))
    #expect(!afterMeeting.contains(phone.privateKey))
    await meetingStore.finish()
    await store.finish()
  }

  @Test func closingAndFinishingChangeNothing() async {
    resetKeys()
    defer { resetKeys() }
    var state = KeyDoorFeature.State(server: server)
    state.step = .connected
    let store = makeStore(client(), state)
    await store.send(.closed)
    await store.send(.finished)
    await store.finish()
  }

  @Test func theWordsAreTheAndroids() {
    #expect(KeyDoorWords.hint().contains("Machines"))
    #expect(KeyDoorWords.hint().contains("Let a Phone Add Keys"))
    #expect(KeyDoorWords.withoutCamera().contains("Machines"))
    #expect(KeyDoorWords.withoutCamera().contains("Let a Phone Add Keys"))
    #expect(KeyDoorWords.unsupported("Studio") == "OpenRho on Studio is too old for this. Update it there, then try again.")
    #expect(KeyDoorWords.unreachable("Studio") == "Couldn’t reach Studio. Check that it’s on and OpenRho is open.")
    #expect(KeyDoorWords.neverReads.contains("It can never read a key."))
    #expect(KeyDoorWords.triesLeft(2) == "Not the right digits. 2 tries left.")
    #expect(KeyDoorWords.triesLeft(1) == "Not the right digits. 1 try left.")
  }
}

private extension KeyDoorFeature.Digits {
  func with(left: Int?) -> Self {
    var copy = self
    copy.left = left
    return copy
  }
}
