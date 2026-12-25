<!-- OpenRho origin: new file — Android's differentiation evidence record. -->

# OpenRho Mobile (Android) differentiation record

OpenRho Mobile is a licensed engineering derivative of `anomalyco/opencode-mobile`
@ `350bbfede47ba0e46a05ab77c1156fbc23cb4ef8` (MIT, snapshot in
`provenance/opencode-mobile-LICENSE.txt`) — not a cosmetic reskin and not a claim of
clean-room implementation. This file records what Android changed, with the evidence
behind each item. The repo-root `docs/DIFFERENTIATION.md` states the product intent;
this file is the Android side's concrete delta and verification status. Provenance for
every modified, excluded, original and retained asset is in `provenance/android.json`.

## Identity

- Application ID `ai.opencode.mobilecode` → `ai.rhobear.openrho` (RHOBEAR namespace);
  `app_name` is **OpenRho**. (`android/app/build.gradle.kts`, `values/strings.xml`.)
- Customer-visible brand strings say OpenRho across base English resources; CLI command
  literals stay literal; translated folders regenerate in the normal translation flow
  (`python3 scripts/translate.py all` + `translations.py all`, **not yet re-run** — a
  follow-up before release).
- Original OpenRho launcher mark (foreground + monochrome vectors) and wordmarks
  (`openrho_wordmark.png` light/night, `ic_openrho_wordmark.xml` for Glance widgets).
  The upstream OpenCode wordmark art and Wisp artwork were removed, not renamed;
  see the exclusion record in `provenance/android.json`.

## Visual system: rhobear-design tokens.css → Android tokens

The design source of truth is `rhobear75/rhobear-design` `tokens.css` (pinned
2026-12-14). It is a web stylesheet, so the values are copied into native tokens in
`core/.../ui/BrandPalette.kt` and `OpenCodeShapes.kt`; this table is the mapping.

| tokens.css (light / night) | Android token | Value used |
| --- | --- | --- |
| `--rb-ground` | `ThemeVariant.canvas` | `#FFFFFF` / `#10192E` |
| `--rb-ground-2` | `canvasWeak` | `#F5F5F7` / `#18233D` |
| `--rb-ground-2` (code band) / night `--rb-field` | `codeBand` | `#F5F5F7` / `#0C1426` |
| `--rb-card` / night `--rb-press` | `userBubble` | `#F5F5F7` / `#24314F` |
| `--rb-press` | `surfaceStrong` | `#E8E8ED` / `#24314F` |
| `--rb-ink` | `text`, `bodyText` | `#1D1D1F` / `#F5F5F7` |
| `--rb-muted` | `textWeak` | `#6E6E73` / `#A9B1C7` |
| `--rb-soft` | `textTertiary` | `#86868B` / `#7F89A3` |
| `--rb-line` | `border` | black 8 % / white 10 % |
| `--rb-fill` | `accent` (buttons, chips, tabs, switches) | `#1D1D1F` ink / `#C6C8CD` silver; the Violet theme: `#5A46C8` / `#A9A3FF` |
| `--rb-blue` | `link`, `signal` (unread dot), `syntaxType` | `#1F6FAE` / `#9AD8FF` |
| the orb | `orb` | `#5A46C8` / `#A9A3FF` in both house looks |
| `--rb-green`, `--rb-green-soft` | `diffAddedText`, `diffAddedFill` | `#13703B` at 14–18 % / night tints |
| `--rb-red`, `--rb-red-soft` | `diffRemovedText`, `diffRemovedFill` | `#BD3D3D` at 12–20 % / night tints |
| `--rb-amber` | `syntaxNumber` | `#8B6213` / `#FFD187` |
| `--rb-radius-xs/s/m/l` (8/12/18/26) | `OpenCodeRadius` xs·control·card·sheet | 8 / 12 / 18 / 26 dp |

House rules kept, per tokens.css: plain grounds inside the app (no pastel wallpaper —
that is RHOBEAR OS home/lock-screen only), colour lives in the orb, icons and pictures, not in
buttons or chips (black first, 25 Dec 2026), state colours never decoration, glass only for surfaces floating over
content (which on Android is the existing `OpenCodeSurfaces` floating fill + hairline,
no blur imitation). Typography is unchanged from the import: Inter for UI text and
OpenMono for code (OFL, texts shipped), the desktop type scale.

## The Rho orb replaces the Wisp orb

Removed (exclusion record): upstream Wisp artwork (`WispOrbCells/Parts/Personality/
Shaders/Sim/Tunables`), `LivingOrbView` and its test.

Since 1.1 the replacement is the house's own dotted orb, `RhoOrbAtWork` (`android/core`,
`ai.rhobear.design.orb`): a dithered ball with three smaller balls in orbit, copied unchanged
from rhobear-design `parts/orb-at-work` (tag orb-at-work-v1). It is the call's orb and the sign
on the Working line. `RhoOrbView.kt` keeps the same call-moment semantics as upstream
(`RhoOrbConfig`, `RhoOrbState`) and says what the orb does for each. The RHOBEAR provider tile is black
(`#2F2F33 → #0C0C0E`) with a `waveform.circle` symbol (`VoiceProviderViews.kt`).

## Copy and labels

- The voice engine picker can list **RHOBEAR Omni** (`VoiceEngine.rhobearOmni`,
  provider `rhobear`) gated by the connected server's catalog — a real RHOBEAR engine
  route, not a relabelled competitor engine. Unavailable/failed states surface
  honestly; nothing is silently substituted.
- Listen's copy is OpenRho's own: the `transcript_reply_listen_*` button names and the
  `transcript_listen_*` notes beside it ("Getting the voice ready…", "No sound. Tap !
  for another voice.", …).
- Kept verbatim from the import where the wording is behaviour, not brand:
  "Couldn't …" error voice, Title Case rules, "This Phone" device labels.
- Known leftovers (follow-ups, server-side): `VoiceProviderOption.Brand.openCode`
  title "OpenCode" and `VoiceCallFix.downloadURL` still point at opencode.ai — both
  are upstream server-answer shapes, not app artwork.

## Navigation and behaviour

No structural change: the same screens, flows and system behaviours as the licensed
import (that sameness is the engineering worth preserving, per the root record).
Additions only:

- **Listen on assistant replies (spec §13):** a glyph beside Copy on every reply —
  the phone's own voice reads the reply sentence by sentence, pause/resume, switch
  replies; one playback at a time, stopped when the session closes; a voice without a
  sound says so and offers another one.
- **Pairing visibility (spec §9):** the drawer's other-computers list shows only
  paired servers (minus the current and hidden ones); an unpaired computer's cached
  sessions are never listed or targeted.
- Dictation remains explicit and replaceable: a dictation run touches only the
  DictationClient seam — never a background call or microphone stream
  (`SessionDictationBoundaryTests`).

## Evidence and status

- Parity rows updated in the same commits (`android/docs/parity/{voice,transcript,
  session,drawer,settings,core-ui}.md`); every new file carries an OpenRho origin
  header; exclusions and retained assets recorded in `provenance/android.json`.
- JVM unit tests (this branch, `JAVA_HOME=jdk17`): `:feature:voice` 811 (809 pass; 2
  `VoiceCallLogLiveTests` failures reproduce on the clean baseline worktree and
  pre-date this branch), `:feature:session` 885, `:feature:drawer` 554,
  `:feature:transcript` 249 (1 skipped, env-gated), `:feature:composer` 216 — all
  otherwise green.
- **CODE-READY, LIVE CHECK PENDING.** Same-size upstream/OpenRho screen comparisons
  (required by the root record before release, with human IP counsel review) are not
  attached here: this machine has no Android emulator image, so no screenshots were
  taken. The workflow is ready — `scripts/emu.sh boot|install|shot` (its app ID was
  corrected to `ai.rhobear.openrho.debug`); audio output/routing and the unconfirmed
  server routes (`/v1/voice/speech`, `/v1/account/entitlement`) are likewise pending
  live verification.
