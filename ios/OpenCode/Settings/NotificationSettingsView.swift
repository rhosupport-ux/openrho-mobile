import ComposableArchitecture
import SwiftUI

/// Settings → Notifications: this iPhone's permission, whether the computer
/// sends notifications to it and about what, and In-App Notices.
struct NotificationSettingsView: View {
  let store: StoreOf<HomeFeature>
  @Shared(.inAppNoticeMode) private var noticeMode: InAppNoticeMode
  @AppStorage(NotificationContent.hidesWordsKey, store: UserDefaults(suiteName: AppGroup.identifier))
  private var hidesWords = false

  private var isBlocked: Bool { store.notificationPermission == .disabled }
  private var isUnsupported: Bool { store.isPushOffered == false }

  private var footer: String {
    if isUnsupported { return "Update OpenRho on this computer to get notifications." }
    if isBlocked { return "Notifications are off. Turn on Allow Notifications in iOS Settings." }
    if store.isNotificationsOn {
      return "A notification says what it is about: the session, the question, or how the answer begins. It travels locked, and only this \(ThisDevice.name) can open it."
    }
    return "Get a notification when a session finishes, asks a question or needs permission."
  }

  var body: some View {
    List {
      Section {
        Toggle("Notifications", isOn: Binding(
          get: { store.isNotificationsOn },
          set: { store.send(.notificationsToggled($0)) }
        ))
        .disabled(isUnsupported || isBlocked || store.isChangingPushSetting)
        .accessibilityIdentifier("notifications-switch")

        if store.isNotificationsOn {
          SettingsMenuRow(
            "Notify About",
            value: store.pushSetting.level.title,
            selection: Binding(
              get: { store.pushSetting.level },
              set: { store.send(.notifyAboutPicked($0)) }
            )
          ) {
            ForEach(PushLevel.allCases) { level in
              Text(level.title).tag(level)
            }
          }
          .accessibilityIdentifier("notifications-level")

          Toggle("Hide Words on the Lock Screen", isOn: $hidesWords)
            .accessibilityIdentifier("notifications-hide-words")
        }

        if isBlocked, !isUnsupported {
          Button("Open iOS Settings") { store.send(.openNotificationSettingsTapped) }
        }
        if let error = store.notificationSetupError {
          Text(error).font(.footnote).foregroundStyle(ThemePalette.stopped)
        }
      } header: {
        Text("This \(ThisDevice.name)")
      } footer: {
        Text(footer)
      }

      Section {
        SettingsMenuRow(
          "In-App Notices",
          value: noticeMode.title,
          selection: Binding(
            get: { noticeMode },
            set: { store.send(.settings(.inAppNoticeModeChanged($0))) }
          )
        ) {
          ForEach(InAppNoticeMode.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        }
        .accessibilityIdentifier("experimental-in-app-notices")
      } footer: {
        Text("Names sessions needing your input or finishing at the drawer button.")
      }
    }
    .navigationTitle("Notifications")
    .screenName("Settings › Notifications")
    .navigationBarTitleDisplayMode(.inline)
    .task {
      store.send(.notificationSettingsRequested)
      store.send(.notificationOfferRequested)
    }
  }
}
