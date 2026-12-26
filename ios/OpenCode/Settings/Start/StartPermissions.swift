import AVFoundation
import ComposableArchitecture
import UserNotifications

/// What the first start may ask the phone for.
nonisolated enum StartPermission: Equatable, Sendable { case tell, hear, see }

/// The system's own question for one of them; true when the person said yes.
nonisolated enum StartPermissionsKey: DependencyKey {
  static let liveValue: @Sendable (StartPermission) async -> Bool = { permission in
    switch permission {
    case .tell: (try? await UNUserNotificationCenter.current().requestAuthorization(options: SessionNotifications.authorizationOptions)) == true
    case .hear: await AVAudioApplication.requestRecordPermission()
    case .see: await AVCaptureDevice.requestAccess(for: .video)
    }
  }
  static let testValue: @Sendable (StartPermission) async -> Bool = { _ in false }
}

extension DependencyValues {
  nonisolated var startPermission: @Sendable (StartPermission) async -> Bool {
    get { self[StartPermissionsKey.self] }
    set { self[StartPermissionsKey.self] = newValue }
  }
}
