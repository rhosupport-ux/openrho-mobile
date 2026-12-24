import Dependencies
import LocalAuthentication

/// The phone's own lock (Face ID, Touch ID or its passcode), opened in the
/// moment a choice needs it.
nonisolated struct PhoneLock: Sendable {
  nonisolated enum Answer: Equatable, Sendable {
    case opened, stayedShut
    /// The phone has no passcode.
    case noLock
  }

  var open: @Sendable (_ reason: String) async -> Answer
}

nonisolated extension PhoneLock: DependencyKey {
  static let liveValue = Self { reason in
    let context = LAContext()
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .noLock }
    let opened = try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    return opened == true ? .opened : .stayedShut
  }
  static let testValue = Self { _ in .stayedShut }
}

nonisolated extension DependencyValues {
  var phoneLock: PhoneLock {
    get { self[PhoneLock.self] }
    set { self[PhoneLock.self] = newValue }
  }
}
