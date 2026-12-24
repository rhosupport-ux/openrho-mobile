# Releasing

Releases ship `dev` to Google Play. `.github/workflows/android-release.yml` and `.github/release/android/` are
the release boundary: changes there need a maintainer's review (`.github/CODEOWNERS` and branch protection).

## Branches

Feature branch → squash-merged PR into `dev`, the default branch. CI (`ci.yml`) must pass to
merge. `dev` blocks deletion and force pushes.

## Cutting a release

`android-release.yml` runs from `dev` at noon and 6 p.m. Central with a patch bump. It skips when nothing
under `android/` changed since the last release or `ci.yml` hasn't passed on its commit yet (a run still
going waits for the next release time). To release now, or with a bigger bump:

```sh
gh workflow run android-release.yml --ref dev -f bump=patch   # or minor, major
```

A dispatch fails instead of skipping. Each run:

1. **plan** picks the version: the latest `android/vX.Y.Z` tag bumped by `bump`.
2. **build** builds the unsigned `:app:bundleRelease` and `:app:assembleRelease` with no secrets
   and reports the digest of their `SHA256SUMS`.
3. **publish** (environment `release`, allowed only on `dev`) checks out only `.github/release/android/`,
   verifies the bundle and APK against that digest, signs the bundle with the Play upload key
   (`sign-bundle.sh`) and the APK with the sideload key (`sign-apk.sh`), uploads the bundle to
   Google Play internal testing and, when the
   `PLAY_OPEN_TESTING` variable of the `release` environment is `true`, puts the same build on open testing (`beta`)
   (`ship-play.sh`). Only then does it tag `android/v<version>` and create the GitHub release with the
   APK attached (`opencode-android.apk`), so a failed run spends no version.

Both Play uploads refuse to commit while Google is reviewing earlier changes (Play's default
would cancel that review and start it again): the step fails and the track stays as it was. Once
Publishing overview shows no changes in review, re-run the failed jobs.

Report the tag, the workflow run and the Play version code.

## What a push to dev does

When it changes `android/`, CI runs `scripts/check.sh` and publishes the debug APK (`ai.rhobear.openrho.debug`, installs
beside the Play build) as the rolling `android/dev-latest` GitHub pre-release for sideloading. Nothing
goes to Play.

## Versions

A release build's `versionName` is its version, from the latest tag and the bump. Other builds
are `0.1.0-<short sha>`. `versionCode` is `android-release.yml`'s run number plus 100, so it only goes
up (Play rejects a code it has seen). Never bump either by hand. Re-running failed jobs keeps
the run number, so if Play already took that code, start a new run instead.

## Credentials

The `publish` job runs in the `release` environment, which only allows `dev`, and reads these
environment secrets, each in the one step that needs it. Fork pull requests never see them.

- `ANDROID_UPLOAD_KEYSTORE_BASE64` and `ANDROID_UPLOAD_KEYSTORE_PASSWORD`: the Play upload key
  (PKCS12), alias from the `release` environment's `ANDROID_UPLOAD_KEY_ALIAS` variable
  (`openrho-upload`). The same key signs the APK on each GitHub release (`sign-apk.sh` holds the
  SHA-256 of its certificate and fails the release before the Play upload when the keystore holds
  any other key). Google holds the key Play installs are signed with, so an install from GitHub and
  one from Play can't update each other.
- `PLAY_SERVICE_ACCOUNT_JSON`: the Play publishing service account.

## Plans in the app

`OC_STORE_PLANS=true` builds an app that sells Lite, Pro and Max through Google Play. `android-release.yml` doesn't set
it, so releases don't sell. Turn it on only when the three products (`ai.rhobear.openrho.lite|pro|max`) are active in
Play Console and the cloud sells them (`RHOBEAR_STORE_PLANS=on`, rhobear-builds). The products need one base plan each:
monthly, renewing by itself, no offer.

## Google Play

- App **OpenRho** `ai.rhobear.openrho` (same ID as iOS).
- Play App Signing holds the app signing key. CI signs uploads with the **upload key** (see
  Credentials). If it's lost or leaks, request an upload key reset in Play Console
  (App integrity → App signing) with a new key's certificate; nothing else changes.
- Internal testing has no Google review: testers on the internal list install from Play once
  they opt in. Closed or open testing needs the store listing, content rating, data safety form
  and privacy policy first.
- Open testing: finish the items above in Play Console, then
  `gh variable set PLAY_OPEN_TESTING -e release --body true`; delete the variable to stop.
- Until Google has reviewed the app once, Play only accepts draft releases ("Only releases with
  status draft may be created on draft app"). `play-promote.sh` then leaves the build as the
  track's draft and the job warns: send it for review in Play Console (Publishing overview →
  Send changes for review).
