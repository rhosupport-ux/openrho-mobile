# Versions and TestFlight

The short rules are in AGENTS.md. This is the detail.

## Versions

- The app version shown in Settings comes from git history (`scripts/version.sh`); nobody
  bumps it. The “Stamp version” build phase writes `OpenCodeVersion` and `OpenCodeCommit`
  (`+` when dirty) into the built Info.plist. Never put it in `MARKETING_VERSION`.
- `MARKETING_VERSION` is set in `Project.swift`, the same on every target. TestFlight builds
  are **9.0.0** and stay there, so TestFlight sits above any App Store version and keeps
  uploading. The App Store build (`APP_STORE=1`) takes `appStoreVersion` (1.0 was the first
  release), raised by hand for each App Store release.
- The build number is the iOS release workflow's run number plus 100, passed as
  `CURRENT_PROJECT_VERSION` at archive time; it only goes up. Never commit a build number or
  upload a build any other way: App Store Connect rejects a number it has seen, and an outside
  upload would collide with the next workflow run.

## Releasing to TestFlight

- `.github/workflows/ios-release.yml` releases `dev` at noon and 6 p.m. Central when `ios/`
  changed since the last release. To release now: `gh workflow run ios-release.yml --ref dev`
  (a dispatch fails instead of skipping). When GitHub drops the job because no arm64 Mac
  was free ("not acquired by Runner"), add `-f runner=macos-26-intel`: same Xcode, separate machines.
- It runs on a GitHub-hosted macOS runner (free on this public repo), in the `release`
  environment, which only allows `dev`. It makes a fresh App Store profile for each target with
  the App Store Connect API (`.github/release/ios/app_store_profiles.py`, named
  `OpenRho <bundle id> App Store`), generates the project with `OPENRHO_TEAM` and
  `OPENRHO_APP_STORE_PROFILES=1` (every target signs manually with Apple Distribution and its
  profile), resolves packages, archives, exports for App Store Connect and uploads. Then it tags
  `ios/v<version>-b<build>` and creates the GitHub release.
- Signing is manual because Xcode's automatic signing with an API key can't put the App Group on
  an identifier (it fails with "Authentication failed ... bearer token"), and Apple's API has no
  App Group calls at all. So the App Group is set up once by the account holder in the developer
  portal (Certificates, Identifiers & Profiles > Identifiers): register `group.ai.rhobear.openrho`,
  then tick it under App Groups on `ai.rhobear.openrho`, `.share` and `.notifications`. The
  profile step stops the run, before the archive, while a profile lacks the group. A capability
  changed in the portal is in the next run, because the profiles are made fresh every time.
- Environment secrets: `IOS_DIST_P12_BASE64` and `IOS_DIST_P12_PASSWORD` (the Apple Distribution
  certificate and key; it goes into a keychain made for the run and deleted after it),
  `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8_BASE64` (an App Store Connect API key with the
  Admin role, which making profiles needs).
- After the upload, App Store Connect processes the build (usually 10–30 minutes); then it
  appears in TestFlight for the internal testing group. `ITSAppUsesNonExemptEncryption` is
  false in Info.plist, so no export-compliance question blocks it. External testing needs Beta
  App Review.
- Keep `Package.resolved` at the repo root committed (`scripts/ensure-project.sh` materializes it
  into the project). Never delete it or broadly upgrade dependencies to fix a resolution error.
- Report the tag, the workflow run and the TestFlight build number.

## Plans in the app

`STORE_PLANS=1` in the environment when the project is generated builds an app that sells Lite, Pro and Max through the
App Store (`StorePlansClient.isOn`). No workflow sets it, so releases don't sell. Turn it on only when Apple has confirmed
the 15% rate, the three products (`ai.rhobear.openrho.lite`, `.pro`, `.max`, one subscription group) are ready in App
Store Connect, and the cloud sells them (`RHOBEAR_STORE_PLANS=on`, rhobear-builds).

## App Store build

The App Store variant is the same `dev` with `APP_STORE=1` in the environment when the
project is generated and built. `Project.swift` then adds the `APP_STORE` Swift compilation
condition to the app, its three extensions and `OpenCodeTests` (every configuration, so a
Debug run or a unit test sees the same app), drops the ScrawlKit package and leaves the
What's New entry files out. Unset (the default, Debug and the TestFlight workflow) nothing
changes. Code behind `#if APP_STORE` / `#if !APP_STORE` is compiled out, so its strings and
symbols aren't in that binary: App Review's scanner reads plain strings (1.0 (718) was
rejected for `itms-services` in a block list).

What the App Store build leaves out or changes:

- **Scrawl and Team Feedback** (recorder, problems board uploads, the three-finger gesture,
  `opencode-ios://scrawl` and `tether` links, `opencode://team/join`): compiled out, not linked.
- **Developer Mode** and everything it uploads (call logs, Report a Problem, the delegator's
  `capture_app_screenshot`), Touch Probe, Motion Watch and Demo Call Audio: off, with no way to
  turn them on. `DeveloperMode` is a stub that uploads nothing.
- **Tuning**: no Tuning Panel, gestures, `opencode://tune` pairing or tune socket
  (`TuningAccess.isAvailable` is false); every `Tunable` reads its baked value. Playgrounds
  are unreachable.
- **Experiments**: Settings › Experimental is gone and every experiment reads off
  (`ExperimentalFeature.isActive`, `ExperimentalFeatures.liveValue`). The Background Call
  intent and its App Shortcut, the screen-request client tool (Share Screen with Agents),
  the in-app browser's routing and Call Memory's `recall_calls` delegator tool are compiled
  out.
- **Private APIs**: compiled out (docs/architecture.md §5); the public fallbacks run.
- **`InternalBuild.isTestFlight`** is false: App Review's install has a sandbox receipt too,
  and must not get TestFlight's default diagnostics.
- **Voice calls go through a server only** (Server Voice: the server's key or its OpenCode
  Console connection). No phone OpenAI/xAI keys, no Your OpenAI Account page, no Grok, no
  voice previews; a This iPhone pick chooses automatically. Without a server that can take
  the call, the call's card says “Couldn’t find an OpenCode server for voice calls.” with
  Voice Settings. On-device dictation is unchanged.
- **Consent**: before a provider (OpenAI or Google) first hears a call, a sheet says so,
  with Continue and Not Now (`VoiceAIConsentSheet`, stored per provider).
- **Settings**: Developer becomes **About** (version, build, Privacy Policy, Support, the
  on-device recorder and Troubleshooting export); Server Details sits under the server card;
  a Privacy Policy row; no What's New.
- The saved-servers keychain item is the App Store build's own
  (`ai.opencode.mobilecode.servers`). On first use it copies the servers and notification
  callbacks a TestFlight install saved under the earlier item (`KeychainStorage.adopt`), so a
  tester who installs it stays paired; phone voice keys are not copied. The earlier item's
  name is the one `kitlangton` string `scripts/app-store-check.sh` allows in the binary.

Build and check it locally (unsigned Release for a generic device, then a string scan of
every executable in the app; it exits non-zero on any hit):

```sh
scripts/app-store-check.sh            # APP_STORE=1 Release build + scan
APP_STORE=1 scripts/ensure-project.sh # then any xcodebuild builds the variant
scripts/ensure-project.sh             # back to the normal project
```

Run unit tests the same way: generate with `APP_STORE=1`, then build and test as usual.
`AppStoreBuildTests` runs only there; suites for compiled-out features skip themselves.

Shipping it to App Review is the same workflow dispatched with `app_store`
(`gh workflow run ios-release.yml --ref dev -f app_store=true`): it generates the project with
`APP_STORE=1`, uploads the build as version `appStoreVersion`, and tags `ios/appstore/v<version>-b<build>`. Choosing its build for the App Store version and
submitting it are the maintainers' call.
