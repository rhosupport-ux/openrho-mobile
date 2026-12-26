# OpenRho Native Voice and Omni Sessions

**Engineering draft:** 2026-12-14  
**Since 2026-12-25:** what follows is the first plan. The phones talk to RHOBEAR Omni through a LiveKit room with the RHOBEAR account alone; see `ios/docs/voice.md` and `android/docs/parity/voice.md`. Settings names Omni only while `api.rhobear.ai` offers it to the account.
**Status:** Direct OpenAI Realtime device call and coding-session delegation passed. OpenRho Mobile now has an unverified native RHOBEAR Omni WebSocket adapter, origin-bound account snapshots, catalog/entitlement probes, grant cleanup, and attached-session targeting; native build and signed-device acceptance remain open. First-clause Listen streaming and gateway-backed Listen voices remain deferred.

**Audience:** OpenRho native mobile, voice runtime, gateway, session, and entitlement engineers.

## 1. Decision

OpenRho does **not** need one omni model to provide coding-capable voice calls.

The product needs realtime behavior: full-duplex audio, streaming transcripts, turn-taking, interruption, tool delegation, recovery, and audible results. A standard LLM or the existing OpenRho coding agent can be the brain behind that behavior.

Ship two engines behind one native call contract:

1. **Hosted Realtime:** the already-working provider engine, using server-brokered OpenAI Realtime for customers who configure it.
2. **RHOBEAR Omni:** RHOBEAR streaming STT, deterministic turn-taking, a standard LLM or OpenRho coding-agent brain, and RHOBEAR streaming TTS.

Both engines emit the same semantic events to the existing native call UI. Neither owns a second session UI, audio engine, waveform, gesture system, or coding runtime.

## 2. Proven baseline

The 2026-12-14 physical-device test established:

- Server Voice lists `gpt-realtime-2.1` as available through the `openai` provider.
- `POST /api/experimental/voice/session` created a Realtime WebSocket session and returned an ephemeral token; the token was not logged.
- The phone sustained a clear two-way Realtime call.
- The Realtime voice agent delegated a user request into this coding session.
- This session received the transcribed instruction, surrounding transcript, and voice framing, then acted on it.
- The voice model did not edit code itself. The OpenCode/OpenRho session remained the execution environment.

The test API credential was stored separately as **OpenAI API voice**, inactive for coding. The existing ChatGPT OAuth coding account remained active. This proves voice setup does not require replacing coding accounts.

## 3. Architecture

```text
┌──────────────────────────── Native OpenRho Mobile ────────────────────────────┐
│ Existing call UI, captions, Living Orb, waveform, haptics, gestures           │
│ Existing session picker and coding-session attachment                         │
│                                      │                                        │
│                         VoiceCallEvent / VoiceAction                          │
│                                      │                                        │
│                         Native VoiceCallCoordinator                           │
│             call state, request IDs, playback, mute, hang-up, resume           │
│                    │                                      │                   │
│          Native Audio Capture                   Native Audio Playout          │
│          AEC / noise control / route            scheduler / flush / levels    │
└───────────────────┼───────────────────────────────────────┼───────────────────┘
                    │                                       │
        ┌───────────┴───────────────┐           ┌───────────┴────────────────┐
        │ Hosted Realtime engine    │           │ RHOBEAR Omni engine        │
        │ provider audio + events   │           │ authenticated voice stream │
        │ built-in speech and turn  │           │                            │
        │ detection where available │           │  STT → Turn controller     │
        │ delegate function call    │           │       → Brain router       │
        └───────────┬───────────────┘           │       → TTS                │
                    │                           └───────────┬────────────────┘
                    │               normalized transcripts, audio, tool calls│
                    └───────────────────┬───────────────────┘
                                        │
                              Voice Delegation Bridge
                     request ID + target session + user words + context
                                        │
                           Existing OpenRho Coding Session
                   standard LLM, tools, files, shell, MCP, permissions,
                   compaction, progress, final response, usage accounting
```

**Key boundary:** voice is a front end and orchestration layer. It does not clone the coding agent. The coding session remains the tool-using brain and source of execution truth.

## 4. Shared native contract

Keep the upstream `VoiceCallEvent` seam. Add an engine implementation, not a second call stack.

Minimum semantic events:

```text
connecting
connected(engine, transport, voiceSessionID, expiresAt?)
reconnected(voiceSessionID)
userSpeechStarted(utteranceID)
userSpeechStopped(utteranceID)
userTranscript(utteranceID, text, final)
assistantResponseStarted(responseID)
assistantTranscript(responseID, delta)
assistantAudio(responseID, chunk, sequence)
assistantResponseDone(responseID, finishReason, audibleDurationMs)
functionCall(callID, responseID?, name, argumentsJSON)
progress(callID, caption)
warning(code, message)
disconnected(reason, recoverable)
ended(reason)
error(code, message, retryable)
```

Minimum actions:

```text
start(target, engine, voice, model?)
appendMicrophoneAudio(frame)
setMuted(Bool)
commitUserTurn()
interruptAssistant(audibleDurationMs)
submitFunctionOutput(callID, outputJSON)
updateInstructions(contextPatch)
retarget(target)
end(reason)
```

Rules:

- Every utterance, response, delegation, and tool result has a stable ID.
- A function result is accepted only for an open `callID` in the same call.
- Every generated audio chunk belongs to one `responseID`; stale responses cannot reach playback.
- Reducer updates are semantic, never per audio frame. Meters and media statistics stay outside the reducer.
- A late result may update its coding session, but must not speak into a replaced or ended call.

## 5. Engine A: Hosted Realtime

Reuse the existing upstream Realtime coordinator and Server Voice routes.

1. Resolve the selected server and stored provider connection.
2. Request `/api/experimental/voice/session` with the Realtime session configuration and transport.
3. Prefer WebRTC on supported release paths; use WebSocket where explicitly selected or as the documented transport-failure fallback.
4. Map provider speech, transcript, response, error, and function-call events into the shared contract.
5. Execute `delegate` through the existing coding-session bridge.
6. Return `function_call_output`, then allow the voice response to speak the result.

Provider specifics remain inside this adapter. No provider event names or ephemeral credentials leak into session UI or entitlement code.

This engine is supported for customer API setups, but it is not the definition of OpenRho voice.

## 6. Engine B: RHOBEAR Omni

“Omni” is the product’s full-duplex multimodal session behavior, not a requirement that one neural network perform every stage.

### 6.1 Streaming STT

Use RHOBEAR ASR behind a replaceable native-runtime interface.

Input:

- PCM16 mono, 24 kHz at the engine boundary.
- Sequenced audio chunks with capture timestamps.
- Explicit start, stop, mute, commit, and cancellation markers.

Output:

```json
{
  "utteranceID": "u_01…",
  "revision": 4,
  "text": "send this to my coding session",
  "stability": 0.93,
  "final": false,
  "startMs": 1200,
  "endMs": 3100
}
```

Requirements:

- Emit low-latency partial hypotheses and one authoritative final transcript.
- Revisions replace prior partial text; they never append duplicates.
- Preserve the user’s words. Do not rewrite a request into a note or invent a delegation.
- Endpointing may use acoustic and semantic evidence, but final text is committed once.
- Recognition engines are replaceable without changing the call reducer.
- Dictation uses the same interface but a separate lifecycle; see §13.

### 6.2 Turn controller

The turn controller arbitrates microphone, STT, brain generation, tool results, and TTS. It owns policy rather than delegating product behavior to whichever model is selected.

States:

```text
idle
listening
endpointing
thinking
delegating
speaking
interrupted
recovering
ended
```

Required policy:

- Do not start a response solely because a short pause occurred.
- Use configurable quiet gaps and semantic completeness; preserve pauses in dictation and thought.
- While the user is speaking, hold nonurgent status and late results.
- Barge-in requires actual user speech evidence, not speaker bleed, a transcript fragment alone, or random noise.
- On accepted barge-in: stop local playout immediately, cancel brain and TTS for the active response, settle the visible caption at what was actually heard, and send truncation/cancellation upstream when supported.
- A tool result must not cut across the user or an active response. It waits for a quiet moment and identifies the earlier request when the conversation has moved on.
- Backchannels, background speech, self-heard TTS, and TV/static noise must not repeatedly trigger turns.
- Mute stops microphone transmission immediately. No silent background streaming.
- All timers are test-clock driven and cancelled when the call ends.

Reuse measured policy from the existing RHOBEAR LiveKit agent and upstream `VoiceTurnTaking`/`QuietGate`; tune from device recordings rather than inventing one universal timeout.

### 6.3 Brain router

The brain is a standard streaming LLM, not necessarily an audio model.

Two modes:

**Conversation mode**

- Input: latest final user utterance, bounded call history, instructions, selected tools, and current app/session context.
- Output: streaming text and structured tool calls.
- Use for ordinary spoken chat and for deciding whether to delegate.

**OpenRho coding-agent mode**

- The voice runtime sends the user’s own request to the attached coding session.
- The existing coding agent performs reasoning, file edits, commands, MCP calls, permissions, and follow-up.
- The voice runtime watches that session for admission, progress, completion, failure, or a question.
- It speaks honest progress and results; it never claims an edit or command happened before the session reports it.

The router may decide locally or through an LLM tool call, but the wire contract is the same:

```json
{
  "name": "delegate",
  "callID": "vc_01…",
  "arguments": {
    "instruction": "the user's request since the previous delegation",
    "transcript_delta": ["user: …", "assistant: …"],
    "voice": "short optional framing",
    "targetSessionID": "ses_…",
    "appContext": {
      "serverID": "srv_…",
      "screenLooking": false
    }
  }
}
```

Delivery is idempotent by `(voiceSessionID, callID)`. The coding session is created only through the existing session-creation path when no target exists.

### 6.4 Streaming TTS

Use RHOBEAR Standard or Premium voices through the existing voice service and catalog.

- Start synthesis on the first speakable clause rather than waiting for the entire response.
- Preserve sentence order with sequence numbers.
- Stream audio into the existing native playback scheduler; do not schedule each packet directly on arrival.
- Use 24 kHz PCM at the engine boundary initially. Encoded transport may be added only with explicit codec negotiation and timestamped decoding.
- Cancel upstream synthesis and flush queued audio on interruption or hang-up.
- Report audible duration so interrupted transcript history matches what the user heard.
- Select actual RHOBEAR voice IDs and names. Do not expose ten competitor labels mapped onto fewer distinct voices.
- Voice changes apply to the next response or next call according to one documented setting.

### 6.5 Delegation lifecycle

```text
User speaks
  → STT partial/final
  → voice brain emits delegate(callID)
  → native bridge stores target + request
  → existing session admits instruction exactly once
  → progress events may produce bounded spoken status
  → session finishes or asks a question
  → result returns with the same callID
  → turn controller waits for an allowed speaking window
  → brain produces a concise spoken result
  → TTS streams it
```

If delivery succeeded but the voice connection dropped, report “the request reached the session” after recovery; never report that the work itself completed without a session result.

## 7. Native reuse map

Retain the managed native fork initially pinned at:

```text
350bbfede47ba0e46a05ab77c1156fbc23cb4ef8
```

Capacitor remains until native acceptance passes.

Reuse:

- `VoiceFeature`, call presentation, captions, Living Orb, haptics, and call history.
- `VoiceCallCoordinator` and `VoiceCallEvent` semantics.
- `VoiceSessionCoordinator`, reconnect/backoff, and uplink observation.
- `VoiceAudioClient`, audio route handling, levels, playback scheduling, and exception guards.
- `VoiceBrokerTransport` and authenticated Server Voice negotiation.
- Existing networking retry budgets, session state, prompt admission, and reply watches.
- Native waveform, raise-to-talk, gestures, screen-away policy, and accessibility behavior.
- Existing `delegate` coding-tool flow and target-session behavior.

Add:

- `RhoVoiceEngine` implementing the common client contract.
- Authenticated RHOBEAR voice transport.
- Omni event mapping into the existing coordinator.
- Server-driven RHOBEAR model and voice pickers.
- Omni-specific recovery and metering evidence.

Do not fork the call UI cosmetically or rewrite functioning upstream subsystems to make the change appear native.

## 8. Server contract

Preferred product route: expose an authenticated RHOBEAR voice session rather than permanently emulating OpenAI.

```text
POST /v1/voice/session
GET  /v1/voice/models
GET  /v1/voice/voices
POST /v1/voice/session/{id}/resume
POST /v1/voice/session/{id}/end
```

`POST /v1/voice/session` selects:

- `engine`: `rhobear-omni` or a hosted provider engine.
- `brain`: `conversation` or `openrho-session`.
- `model`: a real catalog model where applicable.
- `voice`: a real RHOBEAR voice ID.
- `target`: the attached server and coding session, if any.
- `transport`: WebRTC or WebSocket according to client capability.
- `audio`: declared input/output formats.

The response returns short-lived connection credentials and expiry. Provider credentials stay server-side. The phone never receives a long-lived provider key through this route.

An OpenAI-Realtime-compatible adapter may remain a migration/test adapter. It must not become the permanent public RHOBEAR model catalog or require a false `gpt-*` product name.

## 9. Session, context, and history

There is one user-visible coding session regardless of input modality.

- Typed and spoken requests enter the same session transcript and execution queue.
- Voice prompts are marked as voice-originated without hiding the user’s original words.
- A running session accepts follow-ups through the established steer/queue policy.
- Call reconnect seeds only bounded relevant context, not an unbounded transcript dump.
- Include unfinished delegations and unsaid results in recovery state.
- Seed context with explicit roles: user words, assistant words, tool results, and system continuity notes remain distinct.
- Compaction and session switches notify the voice coordinator through existing session state.
- Work already delegated remains attached to its original coding session even if the user views another session.
- Private computer sessions are listed or targeted only after the owning machine is paired and authorized.

## 10. Recovery and network behavior

- Prefer WebRTC for lossy real-time media where supported; WebSocket remains an explicit supported transport for the Omni engine.
- Reconnect with bounded exponential backoff and a single shared retry budget.
- Rotate before session expiry only while no unsafe delegation swap is in progress.
- Buffer only bounded audio during transient setup; never replay stale microphone audio after a long disconnect.
- Preserve stable user utterance and delegation IDs across reconnects.
- After reconnection, reconcile prompt admission and coding-session history before repeating a request.
- Report `reconnecting`, `delivered`, `failed`, and `completed` as different states.
- Ending a call cancels timers, watchers owned by the call, STT, generation, TTS, and playback. It does not cancel already-admitted coding work unless the user explicitly requests that.

## 11. Identity, credentials, and privacy

- Use one RHOBEAR account and gateway entitlement across app surfaces.
- Hosted provider keys live only in the approved server/gateway credential store.
- A customer’s API setup selects a stored credential by ID; it never appears in call logs or client responses.
- ChatGPT OAuth and other coding subscriptions remain separate from API-voice credentials.
- Ephemeral voice tokens are short-lived, redacted, and never persisted in analytics.
- Microphone capture begins only after an explicit call/dictation action and required consent.
- A visible indicator shows capture, mute, reconnect, and playback state.
- No audio is silently streamed in the background.
- Call logs redact credentials and sensitive connection parameters.
- Apply the account’s applicable retention policy; do not infer consent to retain paid-session content from operational telemetry needs.

## 12. Entitlements and metering

One entitlement ledger covers Stripe, Apple, Google, and Microsoft purchases.

```text
Account
 ├─ store receipts / subscriptions / API wallet
 ├─ normalized product entitlements
 ├─ usage records and included allowances
 └─ voice + coding-agent consumption
```

Requirements:

- Purchases are portable across native surfaces where store rules permit; the account entitlement is authoritative after receipt validation.
- Never create independent “iOS voice,” “Android voice,” and “web voice” balances for the same account.
- Meter STT, brain, TTS, and hosted realtime usage distinctly internally, even when sold as one plan.
- Attach account, product, engine, model, voice, duration, and usage IDs to metering records; do not attach raw audio or secrets.
- Check entitlement before session creation and enforce hard limits server-side.
- A coding session admitted before a voice limit is reached does not get falsely marked complete; its remaining execution follows the product’s normal usage policy.
- Return a user-readable renewal, upgrade, top-up, or provider-configuration path when a limit blocks a new call.

## 13. Dictation and universal Listen are separate products paths

### Dictation

- Dictation is STT into the composer, not a two-way call.
- It must not start the brain or TTS.
- Recognition is replaceable through the STT interface.
- Microphone streaming occurs only while the user explicitly started dictation and has not stopped/cancelled it.

### Listen

Every assistant response exposes **Listen**, including historical responses.

- First press starts streaming playback as soon as the first clause is ready.
- Cache audio by message ID, message revision, voice ID, engine, and speech settings.
- Replays use cached audio when the message and settings are unchanged; do not regenerate it.
- Show loading, playing, paused, unavailable, and failed states.
- Stop or switch playback predictably when another response is selected.
- Listen uses the response text already stored; it does not invoke the coding agent again.
- Audio generation is on demand. No background batch synthesis is required.

## 14. Implementation sequence

### Phase 0 — freeze evidence and contracts

- Record the successful Realtime call and delegation as regression evidence.
- Name the common event/action contract and native ownership boundaries.
- Inventory existing RHOBEAR ASR, LLM, TTS, LiveKit, and session-watch interfaces against it.

### Phase 1 — native RHOBEAR engine skeleton

- Add server-driven engine/model/voice selection.
- Implement authenticated session negotiation and one transport.
- Connect capture and playout without changing call presentation.
- Keep Hosted Realtime working as the control engine.

### Phase 2 — one complete Omni turn

- Stream STT partial/final.
- Send final text to a standard LLM.
- Stream first-clause TTS and captions.
- Add clean hang-up, errors, and metering.

### Phase 3 — coding delegation

- Reuse the existing session attachment and prompt-admission paths.
- Implement idempotent `delegate`, progress, result, and question handling.
- Prove typed and spoken messages converge in the same coding session.

### Phase 4 — interruption and recovery

- Add turn controller, barge-in, cancellation, truncation, reconnect, and expiry rotation.
- Test self-hearing, noisy environments, delayed results, and network changes.

### Phase 5 — product completion

- Entitlement ledger integration, real catalogs, universal Listen, dictation parity, accessibility, privacy UX, and physical-device acceptance.
- Keep Capacitor until native acceptance is signed off.

## 15. Acceptance gates

### Common call behavior

- Clear full-duplex physical calls on iOS and Android.
- No duplicate captions, responses, prompts, or audible results.
- Mute immediately stops uplink and is visible.
- Hang-up leaves no recorder, player, watcher, or retry timer alive.
- Route changes and interruptions do not crash or corrupt the native audio engine.

### Omni pipeline

- Partial STT revisions replace rather than duplicate text.
- A standard non-audio LLM can complete a voice conversation through the pipeline.
- First response audio begins within the measured latency budget on the agreed test network.
- Barge-in flushes local audio promptly and prevents stale TTS from returning.
- Speaker output, TV audio, and static do not cause self-sustaining turns.
- Late results name their original request and wait for an allowed quiet moment.

### Coding delegation

- `delegate` reaches the selected existing session exactly once.
- The coding agent, not the voice layer, performs file and shell operations.
- Progress is honest and bounded; completion claims require actual results.
- Permission and question states are not bypassed by voice.
- Reconnection reconciles delivery before retrying.
- Switching the viewed session does not move in-flight work silently.

### Credentials and commerce

- API voice credentials do not replace ChatGPT/Claude coding accounts.
- No provider key or ephemeral token appears in logs, transcripts, analytics, or UI.
- Store purchases resolve to the same account entitlement ledger.
- Usage and limits remain consistent across mobile and web.

### Listen and dictation

- Every assistant response has a working Listen affordance.
- Replay does not regenerate unchanged audio.
- Dictation never starts an unintended call or response.
- Neither feature streams audio without an explicit user action.

## 16. Non-goals

- Renaming a TTS model to `gpt-realtime-2.1`.
- Building a new omni foundation model.
- Permanently presenting RHOBEAR voices through competitor aliases.
- Cloning the coding agent inside the voice runtime.
- Replacing working native audio, waveform, gestures, or session infrastructure.
- Shipping a WebSocket lab adapter as proof that release WebRTC works.
- Treating successful message delivery as successful code execution.

## 17. Evidence map

- `upstream/ios/OpenCode/Voice/RealtimeProtocol.swift`: Realtime session payload and events.
- `upstream/ios/OpenCode/Voice/RealtimeClient.swift`: WebRTC/WebSocket connection path.
- `upstream/ios/OpenCode/Voice/VoiceCallCoordinator.swift`: response, interruption, and function-output lifecycle.
- `upstream/ios/OpenCode/Voice/VoiceTranscript.swift`: `delegate` and `end_voice_session` tools.
- `upstream/ios/OpenCode/Voice/ServerVoiceClient.swift`: broker request/response contract.
- `upstream/ios/docs/voice.md`: call UX, routing, turn behavior, and native primitives.
- `upstream/ios/docs/voice-gpt-live.md`: measured turn-taking, progress, delegation, and recovery lessons.
- `rho/packages/core/src/voice.ts`: stored-key selection and Server Voice availability.
- `rho/packages/ai/src/experimental/realtime.ts`: session negotiation and provider endpoints.
- `builds/cloud/try-speakers.json`: actual RHOBEAR public voice names and mappings.
- The RHOBEAR voice agent (server side, not in this repo): the existing ASR → LLM → TTS runtime and external-brain seam.
- `CALL-FEASIBILITY.md`: protocol feasibility and bounded adapter findings.

## 18. Bottom line

The proven external behavior is a voice agent passing structured work to a real coding session. OpenRho can reproduce that behavior with a modular STT → turn controller → standard LLM/coding agent → TTS pipeline.

The message handoff is small. The product work is making that handoff reliable under live audio, interruption, network failure, session movement, permissions, and billing while preserving the native experience already built.
