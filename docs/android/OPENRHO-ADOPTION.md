# OpenRho Android adoption record

**Date:** 2026-12-14 · **Baseline:** upstream `anomalyco/opencode-mobile` @ `350bbfede47ba0e46a05ab77c1156fbc23cb4ef8` (MIT), repo baseline commit `497c5b6cef957b6ac5ed8e534305d83058125923`.

This is the Android half of the OpenRho Mobile adoption: what the upstream tree already is, what each
area becomes in OpenRho, and the evidence for each call. Statuses: **KEEP** (works, stays), **CHANGE**
(modified for OpenRho), **EXCLUDE** (removed; recorded in `provenance/android.json`), **NEEDS BACKEND**
(client-side seam added; server route must follow).

The fixed acyclic module graph (`settings.gradle.kts`) and the dependency-client architecture are
preserved. No React Native, Flutter, KMP UI, or web-view shell; no rewrite of working audio, network,
or session systems.

## App and modules

| Area | Evidence | Call |
| --- | --- | --- |
| `:app` shell (MainActivity, AppFeature, connection screen) | `app/…/AppView.kt`, `AppFeature.kt` | KEEP structurally; CHANGE identity (application ID, name, icon, brand copy) |
| `:core` store/deps/shared keys/log/haptics/design system | `core/…/store`, `…/dependencies`, `…/ui` | KEEP architecture; CHANGE theme tokens to the RHOBEAR house look |
| `:server` OpenCodeClient, NetworkRetry, SSE | `server/…/OpenCodeClient.kt` | KEEP; ADD RHOBEAR account/entitlement client boundary |
| Fixed module graph | `android/settings.gradle.kts` | KEEP (never edited) |
| iOS-parity tracking | `android/docs/parity/*.md` | KEEP; rows updated in the same commits as changes |

## Session, networking, recovery

| Area | Evidence | Call |
| --- | --- | --- |
| REST snapshots authoritative, SSE invalidates/projects | `server/…`, parity `server.md` | KEEP |
| Session reducer, prompt admission, steer/queue, permissions, reply watches | `feature/session/…`, `voice/VoiceAdmission.kt`, `voice/ReplyWatch.kt` | KEEP |
| Server switching + pairing (QR scan, manual) | `feature/settings/…/connection`, `ConnectForm.kt`, zxing decode | KEEP; private-computer sessions stay hidden until their machine is paired/authorized (test added) |
| Coding-session history | `feature/drawer/…` (HomeFeature) | KEEP |

## Transcript

| Area | Evidence | Call |
| --- | --- | --- |
| Transcript list, grouping, rows, disclosure | `feature/transcript/…` | KEEP |
| Reply actions (copy glyph) | `rows/ReplyActions.kt`, `rows/TranscriptEntryView.kt` | CHANGE: add Listen action on every finished reply, incl. historical rows (new `TranscriptAction.ListenTapped`) |

## Composer and dictation

| Area | Evidence | Call |
| --- | --- | --- |
| Composer, attachments, autocomplete, queued messages | `feature/composer/…` | KEEP |
| Dictation | `DictationClient.kt`, `LiveDictation.kt`, `DictationAudio.kt` | KEEP: already a replaceable recognizer (`DictationEngine`), explicit press-token lifecycle (begin/start/stop/cancel), bounded pending audio, no background streaming, mic only live during a press. Lifecycle tests retained and extended |

## Settings and pairing

| Area | Evidence | Call |
| --- | --- | --- |
| Settings graph, Voice pages | `feature/settings/…/VoiceSettingsView.kt`, `VoiceProviderPage.kt` | KEEP structure; CHANGE: RHOBEAR Omni engine/model/voice rows fed by server catalogs with availability/entitlement state |
| Voice provider pick (Automatic/Phone/Saved server) | `voice/VoiceProvider.kt`, `VoiceBroker`, `VoicePick` | KEEP; CHANGE: add `rhobear-omni` route resolution; never silently "connected" when unconfigured |

## Media and system

| Area | Evidence | Call |
| --- | --- | --- |
| Media viewer, in-app browser, image cache | `feature/media/…` | KEEP |
| Share, widgets (Glance), notifications (FCM behind interface) | `feature/system/…` | KEEP |

## Voice engines

| Area | Evidence | Call |
| --- | --- | --- |
| `VoiceCallClient`/`VoiceCallEvent` seam | `voice/VoiceCallClient.kt`, `VoiceCallEvent.kt` | KEEP (it is the contract the Omni doc §4 names) |
| Hosted Realtime (OpenAI) | `RealtimeClient.kt`, `VoiceCallCoordinator.kt`, `RealtimeProtocol.kt` | KEEP (control engine; stays working) |
| GPT-Live + Server Voice broker + delegation | `LiveClient.kt`, `LiveCallCoordinator*.kt`, `ServerVoiceClient.kt`, `VoiceDelegator*.kt` | KEEP (upstream value; delegation correlation reused) |
| Gemini Live | `GeminiLiveClient.kt`, `GeminiCallCoordinator.kt` | KEEP (upstream capability) |
| Grok | `VoiceEngine.grok` | KEEP |
| **RHOBEAR Omni** | — | **ADD** `RhoOmniClient`/`RhoOmniProtocol`/`RhoOmniCallCoordinator` behind the same seam; **NEEDS BACKEND** for `/v1/voice/*` (client ships against the documented contract with fakes; availability comes from the server catalog + entitlement, never faked) |
| `VoiceSessionCoordinator` (rotation, reconnect, backoff, uplink) | `VoiceSessionCoordinator.kt` | KEEP: the Omni coordinator subclasses it like the others |
| `VoiceAudioClient` capture/playout, route handling, levels | `VoiceAudioClient.kt`, `VoiceAudioEngine.kt`, `VoiceAudioCapture.kt` | KEEP: reused by Omni; no second audio engine |
| Turn taking / quiet gate | `VoiceTurnTaking.kt`, `VoiceQuietGate.kt` | KEEP; reused policy hooks for Omni turn controller |

## Living Orb / Wisp artwork

| Area | Evidence | Call |
| --- | --- | --- |
| Orb→card→sheet stages, direct-drag, mute/end, transcript, haptics, accessibility | `FloatingCall*.kt`, `VoiceCallCues.kt`, `VoiceHapticEngine.kt` | KEEP behavior |
| Wisp generative artwork (`WispOrb*`, `LivingOrbView`) | `WispOrbCells.kt`, `WispOrbShaders.kt`, `WispOrbSim.kt`, `WispOrbParts.kt`, `WispOrbPersonality.kt`, `WispOrbTunables.kt`, `LivingOrbView.kt` | **EXCLUDE**: replaced by original `RhoOrbView` presentation modeled on the owner-approved Rho reference (`rhobear75/prototyping` `tank/rho-orb/sources/app-20261030/web/rho1/`): layered glass membranes, plasma iris with mood palettes, swimming lights, levitation, spring squash. Exclusion recorded in `provenance/android.json` |
| DotScope waveform | `DotScope*.kt` | KEEP (waveform behavior; colors move to house tokens) |

## Audio, waveform, gestures, haptics, foreground call service, call history, delegation

| Area | Evidence | Call |
| --- | --- | --- |
| Full-duplex capture/playout, AEC route | `VoiceAudioEngine.kt`, `VoiceAudioCapture.kt` | KEEP |
| Waveform | `DotScopeView.kt`, `DotScopeSimulation.kt` | KEEP |
| Gestures (raise-to-talk, drag) | `RaiseToEar.kt`, `FloatingCall.kt` | KEEP |
| Haptics | `VoiceHapticDesign.kt`, `VoiceHapticEngine.kt`, `core/…/haptics` | KEEP |
| Ongoing-call foreground service | `VoiceCallService.kt`, `AndroidManifest.xml` (mic FGS) | KEEP |
| Call history | `VoiceCallLog.kt`, `VoiceCallLogView.kt`, `VoiceCallRows.kt` | KEEP |
| Delegation into coding sessions | `VoiceFeatureDelegation.kt`, `VoiceSessionDelegator.kt`, `VoiceDelegator*.kt` | KEEP; `delegate` calls stay correlated by call ID and target the attached OpenRho session |

## Listen (universal TTS on assistant responses)

| Area | Evidence | Call |
| --- | --- | --- |
| Listen affordance | — | **ADD**: `SpeechClient` (replaceable), `SpeechCache` keyed by message ID + revision + voice + speech settings, `ListenController` with loading/playing/paused/failed states, Listen glyph on every reply row. Replay never regenerates unchanged audio; never invokes the coding agent. **NEEDS BACKEND** for the streaming speech route; client is interface-first with fakes for tests |

## Account and entitlement

| Area | Evidence | Call |
| --- | --- | --- |
| One RHOBEAR ledger | `docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md` §12 | **ADD** `RhoAccountClient` boundary in `:server` (entitlement read + voice entitlement projection). No Android-only balance or store-specific entitlement DB. **NEEDS BACKEND**: exact route list in the PR; tests run on fakes |

## Identity and art

| Area | Evidence | Call |
| --- | --- | --- |
| Application ID | `app/build.gradle.kts` (`ai.opencode.mobilecode`) | CHANGE → `ai.rhobear.openrho` (non-colliding RHOBEAR ID) |
| App name | `app/…/res/values/strings.xml` | CHANGE → "OpenRho" |
| Launcher icon | `app/…/mipmap-anydpi/ic_launcher.xml`, `drawable/ic_launcher_*.xml` | EXCLUDE upstream art; ADD original OpenRho mark (layered Rho orb, house violet) as vector drawables |
| Brand palette | `core/…/ui/BrandPalette.kt` | CHANGE → RHOBEAR house tokens from `rhobear75/rhobear-design` `tokens.css` (grounds, ink, one violet accent, state colors, radii), applied through `core/ui` theme definitions, not a find/replace |
| Inter / OpenMono fonts | `core/…/assets` (OFL) | KEEP (licensed; house mono rule respected for code) |
| Sounds (call cues) | `VoiceCallSounds.kt`, generated cue banks | KEEP functional cues (synthesized in code, no sampled art); re-voiced to Rho cue design where they were upstream-distinctive |
| Store/marketing copy, screenshots | none in tree (checked) | n/a |

## Provenance and tests

- MIT notices preserved (`LICENSE`, `THIRD_PARTY_NOTICES.md`, `provenance/opencode-mobile-LICENSE.txt`).
- Every copied-and-modified source file keeps an origin header; `provenance/android.json` records
  upstream SHA, file, license, and modification class.
- New OpenRho features live in new files (`RhoOmni*`, `RhoOrb*`, `Listen*`, `Speech*`, `RhoAccount*`).
- No new dependencies are added for this PR; everything uses the existing catalog
  (`gradle/libs.versions.toml`) — OkHttp for the Omni WebSocket, Media3 for Listen playback,
  kotlinx.serialization for wire types.
- Focused tests: route resolution, catalog failure states, Omni transcript/audio event mapping,
  cancellation, delegation call-ID correlation, pairing visibility, Listen cache/replay, dictation
  lifecycle. Verification: `scripts/check.sh` per touched module; live-device work reported as
  `CODE-READY, LIVE CHECK PENDING`.
