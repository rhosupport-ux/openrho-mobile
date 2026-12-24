# `OpenCodeNotifications`: Notification Service Extension

Spec: [docs/drawer-and-settings.md](../docs/drawer-and-settings.md).

## What lives here

- `NotificationService.swift` (`UNNotificationServiceExtension` rewriting the engine's push messages, and keeping their order).
- `Info.plist` & `OpenCodeNotifications.entitlements`.

## Shared files compiled from `OpenCode/` (`Project.swift`)

`OpenCodeNotifications` links no external packages. It shares `NotificationCrypto.swift`, `PushMessage.swift`, `PushShown.swift`, `PushLedger.swift`, `NotificationKeyStore.swift` and `NotificationContent.swift` with the app to authenticate and decrypt previews locally. `AppBadgeLedger.swift` counts a verified session for the active server’s `ref`, skipping muted or currently viewed sessions.

`PushMessage` is the one reader of the engine’s JSON (`v`, `type`, `id`, `time`, `sessionID`, `data`, …); `PushShown` turns a message into the title and one line by kind, with Android’s words; `PushLedger` keeps a later `time` and a clear for an hour-plus (a day), in the App Group’s defaults.

## Invariants & traps

- **Server `ref` matching:** `AppBadgeLedger.badge(afterPushFor:ref:)` only updates the badge when the push's `ref` matches the active server's notification `ref`.
- **Keep the extension standalone:** The crypto, message, words and ledger files use Foundation and CryptoKit only (the seal package runs them on Linux); never import SwiftUI or ComposableArchitecture into the shared push code.
- **Order before words:** A message older than its clear is shown silent and passive (“Already answered”), never with the old question. A new message under an id Notification Center still holds removes the older one by opening its box, and a clear removes only messages whose `time` is not later than its own.
- **Thread:** `<ref>:<sessionID>`; with no session it is only `<ref>`. Clearing reads the session from the thread first, the box only when it isn’t there.

## Verification

- Unit: `AppIconBadgeTests`, `PushMessageTests`.
- UI: `AppIconBadgeUITests`, `SettingsPushLabTests` (`~/bin/mac-sim-lease -- scripts/test-tier.sh area drawer` / `area settings`).
