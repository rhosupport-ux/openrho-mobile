# OpenRho Mobile

The OpenRho apps for iPhone and Android, the notification relay, and the packages they share.
OpenRho is RHOBEAR's coding harness; the apps pair with an OpenRho (or OpenCode-protocol) server
you run, so you can follow and steer your sessions from your phone.

| Folder | What | Stack |
| --- | --- | --- |
| [ios/](ios/) | OpenRho for iPhone | SwiftUI, TCA, Keel `Project.swift` |
| [android/](android/) | OpenRho for Android | Kotlin, Jetpack Compose, Gradle |
| [relay/](relay/) | Notify relay: completion callbacks to APNs and FCM | Cloudflare Worker, Bun |
| [packages/voice-logs/](packages/voice-logs/) | Developer voice log sink | TypeScript, Worker |

OpenRho Mobile is a derivative of [OpenCode Mobile](https://github.com/anomalyco/opencode-mobile)
(MIT). What changed and why is in [PROVENANCE.md](PROVENANCE.md), [provenance/](provenance/) and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Join in

Fork it, build it, make it yours: the license is MIT ([LICENSE](LICENSE)).

- Build the iPhone app: [ios/README.md](ios/README.md) (Xcode 26, iOS 26 simulator; no Apple team
  needed for the simulator).
- Build the Android app: [android/README.md](android/README.md).
- Found a bug or want something? Open an [issue](../../issues); the templates ask for what we need.
  Pull requests from outside the maintainers are closed automatically with a pointer to issues
  (`.github/workflows/close-outside-prs.yml`), because releases are built from this repo: describe
  the change in an issue and we will bring it in.
- Questions: support@rhobear.ai.

## Branches and releases

Every change merges to `dev`. Each app ships on its own from `dev`, on GitHub-hosted runners:

- iOS: `.github/workflows/ios-release.yml` archives and uploads to TestFlight and tags
  `ios/v<version>-b<build>` ([ios/docs/releasing.md](ios/docs/releasing.md)).
- Android: `.github/workflows/android-release.yml` signs the bundle and puts it on Google Play
  internal testing and tags `android/v<version>` ([android/docs/releasing.md](android/docs/releasing.md)).

Both run at noon and 6 p.m. Central when their app changed, or when dispatched from `dev`. Signing
keys live only in the `release` environment's secrets, which only `dev` can use; forks and pull
requests never see them. `main` follows `dev` for the drift-name guard.

## How this repo stays in step

RHOBEAR develops OpenRho Mobile in a private working repository and publishes here. This public
repository started as one fresh commit of that source (no private history). Until the maintainers
move development here, every change lands in the private repository first and is then copied to
`dev` here as one commit per sync, after the same checks this repo runs before its first push:
a secret scan (gitleaks), the drift-name guard (`tools/no-drift-names.mjs`), and a check that no
internal process files, infrastructure details or personal data come across. Releases are only
ever built from this repository.
