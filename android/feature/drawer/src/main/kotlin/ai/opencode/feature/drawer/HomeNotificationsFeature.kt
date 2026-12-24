package ai.opencode.feature.drawer

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.NotificationsStatus
import ai.opencode.feature.system.notifications.NotificationPermission
import ai.opencode.feature.system.notifications.NotificationPermissionClient
import ai.opencode.feature.system.notifications.PushKind
import ai.opencode.feature.system.notifications.PushSetting
import ai.opencode.feature.system.notifications.PushTold
import ai.opencode.feature.system.notifications.SessionNotificationsClient
import ai.opencode.server.OpenCodeServer

/**
 * This phone's notifications from one server, as Settings › Notifications shows and changes them.
 * Home supplies the current server and keeps [NotificationsStatus] as `notificationState`.
 */
class HomeNotificationsFeature : Reducer<HomeNotificationsFeature.State, HomeNotificationsFeature.Action> {
    data class State(val server: OpenCodeServer, val status: NotificationsStatus = NotificationsStatus())

    sealed interface Action {
        /** Notifications opened, or the app came back to it. */
        data object SettingsRequested : Action
        data class Loaded(val permission: NotificationPermission, val setting: PushSetting) : Action
        /** Asks the server whether it sends notifications at all. */
        data object OfferRequested : Action
        data class OfferLoaded(val isOffered: Boolean?) : Action
        data class Toggled(val isOn: Boolean) : Action
        data class KindToggled(val kind: PushKind, val isOn: Boolean) : Action
        data class Changed(val permission: NotificationPermission, val setting: PushSetting, val error: String?) : Action
        data object AndroidSettingsTapped : Action
        /** Shows Android's permission prompt. */
        data object PermissionWanted : Action
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> {
        val status = state.status
        return when (action) {
            Action.SettingsRequested -> {
                if (!dependency(SessionNotificationsClient).isAvailable) return Reduced(state)
                load(state, asks = false)
            }

            Action.OfferRequested -> {
                val sessionNotifications = dependency(SessionNotificationsClient)
                val server = state.server
                Reduced(state, Effect.run { send -> send(Action.OfferLoaded(sessionNotifications.isOffered(server))) })
            }

            is Action.Loaded -> Reduced(
                state.copy(
                    status = status.copy(
                        permission = action.permission,
                        // The permission prompt brings the app back while a change is still on its way.
                        setting = if (status.isChanging) status.setting else action.setting,
                    ),
                ),
            )

            is Action.OfferLoaded -> Reduced(state.copy(status = status.copy(isOffered = action.isOffered)))

            is Action.Toggled -> change(state, status.setting.copy(isOn = action.isOn))

            is Action.KindToggled -> {
                val off = status.setting.off
                change(state, status.setting.copy(off = if (action.isOn) off - action.kind else off + action.kind))
            }

            is Action.Changed -> Reduced(
                state.copy(status = status.copy(permission = action.permission, setting = action.setting, isChanging = false, error = action.error)),
            )

            Action.AndroidSettingsTapped -> {
                val notificationPermission = dependency(NotificationPermissionClient)
                Reduced(state, Effect.run { notificationPermission.openSettings() })
            }

            Action.PermissionWanted -> load(state, asks = true)
        }
    }

    /** Reads Android's permission, asking for it first when [asks], and this phone's choice. */
    private fun load(state: State, asks: Boolean): Reduced<State, Action> {
        val sessionNotifications = dependency(SessionNotificationsClient)
        val notificationPermission = dependency(NotificationPermissionClient)
        val serverKey = state.server.persistenceID
        return Reduced(
            state,
            Effect.run { send ->
                val permission = if (asks) notificationPermission.request() else notificationPermission.status()
                send(Action.Loaded(permission, sessionNotifications.setting(serverKey)))
            },
        )
    }

    private fun change(state: State, wanted: PushSetting): Reduced<State, Action> {
        val status = state.status
        if (status.isChanging) return Reduced(state)
        val previous = status.setting
        val server = state.server
        val sessionNotifications = dependency(SessionNotificationsClient)
        val notificationPermission = dependency(NotificationPermissionClient)
        return Reduced(
            state.copy(status = status.copy(setting = wanted, isChanging = true, error = null)),
            Effect.run { send ->
                var permission = notificationPermission.status()
                if (wanted.isOn && permission == NotificationPermission.NotDetermined) permission = notificationPermission.request()
                if (wanted.isOn && permission != NotificationPermission.Enabled) {
                    send(Action.Changed(permission, previous, null))
                    return@run
                }
                when (sessionNotifications.setSetting(server, wanted)) {
                    PushTold.Told -> send(Action.Changed(permission, wanted, null))
                    PushTold.Failed -> send(Action.Changed(permission, previous, localized(R.string.drawer_notifications_change_error)))
                    PushTold.TooOld -> send(Action.Changed(permission, previous, localized(R.string.drawer_notifications_needs_newer_openrho)))
                }
            },
        )
    }
}
