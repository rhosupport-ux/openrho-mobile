// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import ComposableArchitecture
import Foundation

@Reducer
struct HomeNotificationsFeature {
  /// This phone's notifications from one computer, as Settings › Notifications
  /// shows and changes them. Home supplies the current computer and keeps this
  /// as `notificationState`.
  @ObservableState
  struct Status: Equatable {
    /// Nil until read, and while this build offers no notifications.
    var notificationPermission: NotificationPermission?
    /// This phone's choice for the computer, as last saved or read.
    var setting = PushSetting()
    /// Whether the computer sends notifications at all; nil until it answers.
    var isOffered: Bool?
    var isChanging = false
    var error: String?
  }

  @ObservableState
  struct State: Equatable {
    var server: OpenCodeServer
    var status = Status()
  }

  enum Action: Equatable {
    /// Notifications opened, or the app came back to it.
    case notificationSettingsRequested
    case notificationPermissionLoaded(NotificationPermission)
    /// This phone's saved choice, read with the permission.
    case pushSettingLoaded(PushSetting)
    /// Asks the computer whether it sends notifications at all.
    case notificationOfferRequested
    case notificationOfferLoaded(Bool?)
    case notificationsToggled(Bool)
    case notificationKindToggled(PushKind, Bool)
    case notificationsChanged(NotificationPermission, PushSetting, String?)
    /// Opens iOS's own notifications settings for this app.
    case openNotificationSettingsTapped
    case notificationSettingsOpened(Bool)
  }

  @Dependency(\.notificationPermission) var notificationPermission
  @Dependency(\.sessionNotifications) var sessionNotifications

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .notificationSettingsRequested:
        guard sessionNotifications.isAvailable else { return .none }
        return load(&state)

      case let .notificationPermissionLoaded(permission):
        state.status.notificationPermission = permission
        return .none

      case let .pushSettingLoaded(setting):
        // The permission prompt brings the app back while a change is still on its way.
        if !state.status.isChanging { state.status.setting = setting }
        return .none

      case .notificationOfferRequested:
        guard sessionNotifications.isAvailable else { return .none }
        let server = state.server
        let sessionNotifications = sessionNotifications
        return .run { send in
          await send(.notificationOfferLoaded(await sessionNotifications.isOffered(server)))
        }

      case let .notificationOfferLoaded(isOffered):
        state.status.isOffered = isOffered
        return .none

      case let .notificationsToggled(isOn):
        return change(&state, to: PushSetting(isOn: isOn, off: state.status.setting.off))

      case let .notificationKindToggled(kind, isOn):
        return change(&state, to: state.status.setting.with(kind, isOn: isOn))

      case let .notificationsChanged(permission, setting, error):
        state.status.notificationPermission = permission
        state.status.setting = setting
        state.status.isChanging = false
        state.status.error = error
        return .none

      case .openNotificationSettingsTapped:
        let notificationPermission = notificationPermission
        return .run { send in
          await send(.notificationSettingsOpened(await notificationPermission.openSettings()))
        }

      case let .notificationSettingsOpened(opened):
        state.status.error = opened ? nil : "Couldn’t open Settings. Open iOS Settings and choose Notifications → OpenRho."
        return .none
      }
    }
  }

  /// Reads this iPhone's permission and this phone's choice. Never asks: the
  /// permission prompt comes when the switch is turned on.
  private func load(_ state: inout State) -> Effect<Action> {
    let sessionNotifications = sessionNotifications
    let notificationPermission = notificationPermission
    let serverKey = state.server.persistenceID
    return .run { send in
      let setting = await sessionNotifications.setting(serverKey)
      let permission = await notificationPermission.status()
      await send(.pushSettingLoaded(setting))
      await send(.notificationPermissionLoaded(permission))
    }
  }

  /// Tells the computer the choice, asking for permission first when turning
  /// on and it was never asked.
  private func change(_ state: inout State, to wanted: PushSetting) -> Effect<Action> {
    guard !state.status.isChanging else { return .none }
    let previous = state.status.setting
    state.status.setting = wanted
    state.status.isChanging = true
    state.status.error = nil
    let server = state.server
    let sessionNotifications = sessionNotifications
    let notificationPermission = notificationPermission
    return .run { send in
      var permission = await notificationPermission.status()
      if wanted.isOn, permission == .notDetermined { permission = await notificationPermission.request() }
      guard !wanted.isOn || permission == .enabled else {
        await send(.notificationsChanged(permission, previous, nil))
        return
      }
      switch await sessionNotifications.setSetting(server, wanted) {
      case .told: await send(.notificationsChanged(permission, wanted, nil))
      case .failed: await send(.notificationsChanged(permission, previous, "Couldn’t change notifications. Try again."))
      case .tooOld: await send(.notificationsChanged(permission, previous, "Your computer needs a newer OpenRho."))
      }
    }
  }
}

// Keep Home's public actions stable for AppFeature, views, and existing tests.
extension HomeFeature.Action.AllCasePaths {
  var notifications: AnyCasePath<HomeFeature.Action, HomeNotificationsFeature.Action> {
    AnyCasePath(
      embed: { action in
        switch action {
        case .notificationSettingsRequested: .notificationSettingsRequested
        case let .notificationPermissionLoaded(permission): .notificationPermissionLoaded(permission)
        case let .pushSettingLoaded(setting): .pushSettingLoaded(setting)
        case .notificationOfferRequested: .notificationOfferRequested
        case let .notificationOfferLoaded(isOffered): .notificationOfferLoaded(isOffered)
        case let .notificationsToggled(isOn): .notificationsToggled(isOn)
        case let .notificationKindToggled(kind, isOn): .notificationKindToggled(kind, isOn)
        case let .notificationsChanged(permission, setting, error): .notificationsChanged(permission, setting, error)
        case .openNotificationSettingsTapped: .openNotificationSettingsTapped
        case let .notificationSettingsOpened(opened): .notificationSettingsOpened(opened)
        }
      },
      extract: { action in
        switch action {
        case .notificationSettingsRequested: .notificationSettingsRequested
        case let .notificationPermissionLoaded(permission): .notificationPermissionLoaded(permission)
        case let .pushSettingLoaded(setting): .pushSettingLoaded(setting)
        case .notificationOfferRequested: .notificationOfferRequested
        case let .notificationOfferLoaded(isOffered): .notificationOfferLoaded(isOffered)
        case let .notificationsToggled(isOn): .notificationsToggled(isOn)
        case let .notificationKindToggled(kind, isOn): .notificationKindToggled(kind, isOn)
        case let .notificationsChanged(permission, setting, error): .notificationsChanged(permission, setting, error)
        case .openNotificationSettingsTapped: .openNotificationSettingsTapped
        case let .notificationSettingsOpened(opened): .notificationSettingsOpened(opened)
        default: nil
        }
      }
    )
  }
}
