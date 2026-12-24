# `OpenCode/Settings`: Settings, Connection Scope, Pairing, Onboarding & What’s New

Specs: [docs/drawer-and-settings.md](../../docs/drawer-and-settings.md), [docs/experiments.md](../../docs/experiments.md).

## What lives here

- **Settings & server management:** `SettingsView.swift`, `SettingsRows.swift` (`SettingsRow`, `SettingsIcon`, and `SettingsMenuRow` for every choice in a Settings list), `NotificationSettingsView.swift`, `ModelVisibilitySettings.swift` (Settings › Models, Hide Unused Models), `WhatMayItDo.swift` (Settings › What May It Do: every lasting yes, taken back with a tap), `SettingsPresentation.swift`, `SettingsServers.swift`, `PairingScanner.swift`, `Experimental/` (`ExperimentalFeature`, one file per feature in `Features/`, listed at build time), `ExperimentalFeatures.swift` (groups, the dependency and `@Shared` keys), `VoiceKeySource.swift` (where a call's key lives, the key row's status, and the footer that says who pays), `VoiceServerPicker.swift` (which saved servers can broker a call, the provider catalog, and whether the broker's OpenCode Console connection pays for it), `VoiceProviderPage.swift` (the Voice Provider row, provider page and Your OpenAI Account), `VoiceDelegatorSettings.swift` (Settings › Voice › Delegator picker for the OpenCode Session Delegator experiment), `VoicePage.swift` (Settings › Voice: its four parts, the key and the calls), `VoicePageSections.swift` (the parts' tabs and choices, and Read Aloud's voices), `VoiceKeyEditor.swift` (the phone's key editor, on Voice and Your OpenAI Account).
- **Models on this iPhone:** the row in `SettingsView.swift` opens `Local/PhoneModelsView.swift`, the phone's own models. The page, its client and its words live in `OpenCode/Local/` (see `Local/AGENTS.md`).
- **Controls & Shortcuts (both builds):** `ControlsAndShortcutsView.swift` (the page and its root row), `ControlsAndShortcutsFeature.swift` (the sample Live Activity and Notification Settings). `PlaygroundsSettingsView.swift` holds Developer › Playgrounds.
- **Keys (`Keys/`):** `KeysFeature.swift` and `KeysView.swift` (Settings › Keys: the makers the computer holds a key for, Add a Key, picking one), and `KeyDoorFeature.swift` and `KeyDoorView.swift` (Let This Phone Add Keys: the computer’s code or six digits and its four).
- **About (App Store build):** `AboutView.swift` (Settings › About in place of Developer when `APP_STORE` is set; `AppLinks` holds the privacy policy and support links).
- **RHOBEAR account (`Account/`):** `AccountFeature.swift` (sign-in, the account's computers, sign-out, deletion), `AccountView.swift` (the sheet), `PlanFeature.swift` (the account's plan, and buying Lite, Pro or Max), `PlanSection.swift` (its rows), `StorePlansClient.swift` (StoreKit; `isOn` is false unless the project is generated with `STORE_PLANS=1`). The cloud's calls are `Server/RhobearAccount.swift`; connecting and forgetting servers is `App/AppFeature+Account.swift`.
- **Connection card & health:** `ConnectionCard.swift`, `ConnectionHealth.swift`, `ConnectionMonitor.swift`, `ConnectionScope.swift`, `ConnectionScopeShaders.metal`.
- **Onboarding (`Onboarding/`):** the first run's Resonance onboarding (`ResonanceFeature.swift` its beats and choices, `ResonanceModel.swift` what shows and the field's scene, `ResonanceTunables.swift` palette, geometry and Tunables, `ResonanceView.swift` and its `+Scan`, `+Status`, `+Sheets` pages, `ResonanceParts.swift`, `ResonanceField.swift` and `ResonanceShaders.metal` the Metal field, `ResonanceCamera.swift` the camera client and feed; the flow itself is `App/AppFeature+Resonance.swift`); `OnboardingPlaygroundFeature.swift`, `OnboardingPlaygroundView.swift`, `OnboardingPlaygroundControls.swift`, `OnboardingCamera.swift`, `SignalField.swift`, `SignalFieldShaders.metal`.
- **Send Feedback (`Feedback/`):** `FeedbackFeature.swift` (the form's reducer, on Home), `FeedbackView.swift` (the sheet), `FeedbackClient.swift` (the send and its retries, the window capture and image re-encoding), `FeedbackPayload.swift` (Bellhop's wire types and the report key). Spec: [docs/drawer-and-settings.md#send-feedback](../../docs/drawer-and-settings.md#send-feedback).
- **Appearance:** `AppearanceSettingsView.swift` (themes, `Core/Theme/`).
- **What’s New (`WhatsNew/`):** `WhatsNewEntries.swift` (types), `Entries/` (one file per entry) and the build-time `WhatsNewList.generated.swift` (`scripts/registries.py`, gitignored; all three also compiled into `OpenCodeUITests`), `WhatsNewFeature.swift`, `WhatsNewView.swift`.
- **Does not belong here:** Keychain/AppGroup primitives (`Core/`), server HTTP client (`Server/`), or Diagnostics timeline views (`Diagnostics/`).

## Canonical primitives (reuse, don't duplicate)

- **Shared Metal device:** `ConnectionScope` uses `DotScopeMetalShared` (`Session/AgentActivity/AgentActivityGlyph.swift`) for `MTKView` setup.

## Invariants & traps

- **Experimental features off by default:** Every unfinished or experimental feature is a case of `ExperimentalFeature` (`Experimental/ExperimentalFeature.swift`), defaulting to `false` (`docs/experiments.md`).
- **Pairing scanner simulator support:** `PairingScanner.swift` uses `AVFoundation` (not `DataScannerViewController`) so `isCameraAvailable` is honest on Simulator and falls back cleanly to pasting a pairing link (`{"code","urls"}` JSON or single `https` URL).
- **Typography:** SF everywhere; onboarding's brand marks in `Onboarding/` use its monospaced design.
- **What’s New entries:** Every user-facing change adds one file in `WhatsNew/Entries/` and nothing else; the build generates the list (`docs/drawer-and-settings.md#whats-new`).

## Verification

- Unit: `HapticsAuditTests` (Resonance haptics and beats), `ControlsAndShortcutsTests`, `ConnectionHealthTests`, `ConnectionErrorReportTests`, `WhatsNewTests`, `OnboardingPlaygroundFeatureTests`, `VoiceProviderTests`, `VoiceServerPickerTests`, `KeysFeatureTests`, `KeyDoorFeatureTests`, `HomeKeysTests`.
- UI: `~/bin/mac-sim-lease -- scripts/test-tier.sh area settings`.
