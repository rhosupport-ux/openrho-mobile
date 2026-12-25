import ComposableArchitecture
import Foundation
import Synchronization

/// “Let This Phone Add Keys”: how a phone that reaches its computer from away
/// shows the computer who it is, so the computer may also let it add and pick
/// keys. The computer's code first; without a camera, six digits typed on the
/// computer and four typed here (`KeyDoor`).
///
/// The keys are saved the moment the computer is proven, in this reducer and
/// nowhere else. The person sees the success only after the computer answered
/// one sealed request of this phone. The link read from the screen and the
/// phone's own keys never enter `State`: the meeting in flight lives in
/// `Meetings`, so no state description can print them.
@Reducer
struct KeyDoorFeature {
  /// Why it stopped, each with its own next step for the person.
  enum Problem: Equatable, Sendable {
    /// What the camera read is some other code.
    case otherCode
    case unsupported
    case closed
    case notThatComputer
    /// Three wrong tries.
    case wrongDigits
    /// The computer didn't answer, or the relay couldn't reach it.
    case unreachable
    case other
  }

  enum Step: Equatable, Sendable {
    /// The camera, for the code on the computer's screen.
    case scan
    /// Asking the computer for the values behind the six digits.
    case meeting
    /// `digits` to type on the computer; the computer then shows four to type
    /// here. `left` tries after a wrong one.
    case digits(Digits)
    /// `done` of `KeyDoorFeature.steps` real steps.
    case connecting(done: Int)
    case connected
    case failed(Problem)
  }

  nonisolated struct Digits: Equatable, Sendable {
    var digits: String
    var left: Int?
  }

  @ObservableState
  struct State: Equatable {
    var server: OpenCodeServer
    var step: Step = .scan
    /// This phone is saved as known to the computer; what is left is hearing
    /// it say so.
    var isIn = false
    var celebration: Celebration = .small
    var attempt = 0

    init(server: OpenCodeServer) {
      self.server = server
    }
  }

  enum Action: Equatable, Sendable {
    /// The text of a code, from this screen's own camera only.
    case codeRead(String)
    case noCameraTapped
    case scanInsteadTapped
    case met(KeyDoorClient.Meeting)
    case answerTyped(String)
    case proven(KeyDoorKeys)
    case arrived
    case refused(Problem)
    case retryTapped
    /// The moment is over: the parent closes this and reads its lists again.
    case finished
    case closed
  }

  /// The meeting in flight, keyed by server, out of `State` so no description
  /// of the state can print its keys.
  nonisolated final class Meetings: Sendable {
    private let values = Mutex<[String: KeyDoor.Opening]>([:])

    func put(_ opening: KeyDoor.Opening, for server: String) {
      values.withLock { $0[server] = opening }
    }

    func forget(_ server: String) {
      values.withLock { $0[server] = nil }
    }

    func typed(_ text: String, for server: String) -> KeyDoor.Typed? {
      values.withLock { openings in
        guard var opening = openings[server] else { return nil }
        let result = opening.typed(text)
        switch result {
        case .wrong:
          openings[server] = opening
        case .kept, .over:
          openings[server] = nil
        }
        return result
      }
    }
  }

  nonisolated struct CancelID: Hashable, Sendable {
    var server: String

    init(_ server: OpenCodeServer) {
      self.server = server.persistenceID
    }
  }

  static let steps = 2
  static let answerLength = 4
  private static let nameLimit = 60

  /// What a computer's list of phones calls this one: its model.
  static var phoneName: String {
    String(PairedDeviceName.current.prefix(Self.nameLimit))
  }

  private let meetings = Meetings()

  @Dependency(\.keyDoor) var keyDoor
  @Dependency(\.haptics) var haptics

  init() {}

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case let .codeRead(text):
        guard state.step == .scan else { return .none }
        meetings.forget(state.server.persistenceID)
        guard let code = KeyDoor.Scanned(scanned: text) else {
          return failed(&state, .otherCode)
        }
        state.step = .connecting(done: 0)
        let server = state.server
        let name = Self.phoneName
        return .merge(
          .run { _ in await haptics.play(.tap) },
          .run { [keyDoor] send in
            do throws(KeyDoorError) {
              await send(.proven(try await keyDoor.scan(server, code, name)))
            } catch {
              await send(.refused(Self.problem(error)))
            }
          }
          .cancellable(id: CancelID(server), cancelInFlight: true)
        )

      case .noCameraTapped:
        guard state.step == .scan else { return .none }
        meetings.forget(state.server.persistenceID)
        state.step = .meeting
        let server = state.server
        let name = Self.phoneName
        return .merge(
          .run { _ in await haptics.play(.tap) },
          .run { [keyDoor] send in
            do throws(KeyDoorError) {
              await send(.met(try await keyDoor.meet(server, name)))
            } catch {
              await send(.refused(Self.problem(error)))
            }
          }
          .cancellable(id: CancelID(server), cancelInFlight: true)
        )

      case .scanInsteadTapped:
        switch state.step {
        case .meeting, .digits: break
        case .scan, .connecting, .connected, .failed: return .none
        }
        meetings.forget(state.server.persistenceID)
        state.step = .scan
        return .cancel(id: CancelID(state.server))

      case let .met(meeting):
        guard state.step == .meeting else { return .none }
        meetings.put(meeting.opening, for: state.server.persistenceID)
        state.step = .digits(Digits(digits: meeting.digits))
        return .none

      case let .answerTyped(text):
        guard case let .digits(step) = state.step, text.count == Self.answerLength else { return .none }
        guard let typed = meetings.typed(text, for: state.server.persistenceID) else {
          return failed(&state, .closed)
        }
        switch typed {
        case let .kept(keys):
          return kept(&state, keys)
        case let .wrong(left):
          state.step = .digits(Digits(digits: step.digits, left: left))
          return .run { _ in await haptics.play(.error) }
        case .over:
          return failed(&state, .wrongDigits)
        }

      case let .proven(keys):
        guard case .connecting = state.step else { return .none }
        return kept(&state, keys)

      case .arrived:
        guard case .connecting = state.step else { return .none }
        state.step = .connected
        return .none

      case let .refused(problem):
        return failed(&state, problem)

      case .retryTapped:
        guard case let .failed(problem) = state.step else { return .none }
        meetings.forget(state.server.persistenceID)
        state.attempt += 1
        if state.isIn, problem == .unreachable {
          return arrive(&state)
        }
        state.step = .scan
        state.isIn = false
        return .none

      case .finished, .closed:
        meetings.forget(state.server.persistenceID)
        return .cancel(id: CancelID(state.server))
      }
    }
  }

  /// The computer is proven: saved at once, before anything else can go wrong.
  private func kept(_ state: inout State, _ keys: KeyDoorKeys) -> Effect<Action> {
    @Shared(.keyDoor) var saved
    let isFirst = saved?.computers.isEmpty ?? true
    $saved.withLock { $0 = keys }
    state.isIn = true
    state.celebration = isFirst ? .big : .small
    meetings.forget(state.server.persistenceID)
    return arrive(&state)
  }

  private func arrive(_ state: inout State) -> Effect<Action> {
    state.step = .connecting(done: 1)
    let server = state.server
    return .run { [keyDoor] send in
      do throws(KeyDoorError) {
        try await keyDoor.arrive(server)
        await send(.arrived)
      } catch {
        await send(.refused(Self.problem(error)))
      }
    }
    .cancellable(id: CancelID(server), cancelInFlight: true)
  }

  private func failed(_ state: inout State, _ problem: Problem) -> Effect<Action> {
    state.step = .failed(problem)
    return .run { _ in await haptics.play(.error) }
  }

  /// What a refusal of the door means at this step.
  static func problem(_ error: KeyDoorError) -> Problem {
    switch error {
    case .unsupported:
      .unsupported
    case .closed, .notLetIn:
      .closed
    case .notThatComputer:
      .notThatComputer
    case .keyGone, .keyFormat, .keyRefused:
      .other
    case let .request(request):
      (request.statusCode ?? 500) >= 500 ? .unreachable : .other
    }
  }
}

/// Every word the key door says, in one place: the Android strings
/// (`settings_keydoor_*`), in the app's own voice.
nonisolated enum KeyDoorWords {
  static let title = "Let This Phone Add Keys"
  static let letIn = "Let This Phone In"
  static let start = "Scan the Code"
  static let noCamera = "No Camera?"
  static let useDigits = "Use a Number Instead"
  static let scanInstead = "Scan the Code Instead"
  static let answerLabel = "Four digits"
  static let digitsInstruction = "On your computer, choose “No camera?” under the code and type this number:"
  static let answerInstruction = "Then type the four digits your computer shows:"
  static let otherCode = "That’s a different code. Scan the one under Let a Phone Add Keys on your computer."
  static let wrongDigits = "Three wrong tries. Start again with new digits."
  static let other = "That didn’t work. Try again."
  static let keyFormat = "That doesn’t look like an API key."
  static let neverReads = "This phone can add a key and pick one. It can never read a key."

  static func hint() -> String {
    "On your computer, open Machines in OpenRho and choose Let a Phone Add Keys."
  }

  static func withoutCamera() -> String {
    "On your computer, open Machines in OpenRho and choose Let a Phone Add Keys. It works with a number too."
  }

  static func cameraOff() -> String {
    "Allow camera access in Settings to scan the code on your computer, or use a number instead."
  }

  static func connecting(_ name: String) -> String {
    "Connecting to \(name)…"
  }

  static func connected(_ name: String) -> String {
    "Connected to \(name)"
  }

  static func unsupported(_ name: String) -> String {
    "OpenRho on \(name) is too old for this. Update it there, then try again."
  }

  static func closed() -> String {
    "That code has run out. Choose Let a Phone Add Keys on your computer again."
  }

  static func notThatComputer(_ name: String) -> String {
    "\(name) isn’t the computer that shows the code, so nothing was connected. Switch to that computer first, then try again."
  }

  static func unreachable(_ name: String) -> String {
    "Couldn’t reach \(name). Check that it’s on and OpenRho is open."
  }

  static func unknownPhone(_ name: String) -> String {
    "\(name) doesn’t know this phone yet. Let it add keys first."
  }

  static func unknownPhoneDescription(_ name: String) -> String {
    "\(name) doesn’t know this phone yet. Let it in once, then you see its providers here and can add keys from anywhere."
  }

  static func keyGone(_ name: String) -> String {
    "That key is no longer on \(name)."
  }

  static func keyRefused(_ name: String) -> String {
    "\(name) couldn’t save that key."
  }

  static func keyFooter(_ name: String) -> String {
    "Only \(name) can open the key. It’s saved there, and no phone can read it back."
  }

  static func awayFooter(_ name: String) -> String {
    "Keys are saved on \(name). From here you can add OpenAI and Google keys. Everything else is done on your computer."
  }

  static func triesLeft(_ left: Int) -> String {
    left == 1 ? "Not the right digits. 1 try left." : "Not the right digits. \(left) tries left."
  }
}