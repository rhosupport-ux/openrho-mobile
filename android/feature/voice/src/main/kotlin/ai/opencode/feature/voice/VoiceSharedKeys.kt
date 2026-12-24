package ai.opencode.feature.voice

import ai.opencode.core.sharing.FileDirectory
import ai.opencode.core.sharing.SharedKey

/**
 * The voice-typed shared keys, declared here because their value types belong to Voice.
 * [VoiceEngine] (`LiveProtocol.kt`), [ServerVoiceProvider], [ServerVoiceSupport] and
 * [VoiceServerChoice] (`ServerVoiceClient.kt`), [CallVoice] (`CallVoice.kt`),
 * [VoiceTranscriptRecord] (`VoiceTranscript.kt`). Bool and key-chain voice keys
 * (`voiceModeEnabled`, `voiceEngineMigratedToGPTLive`, `openAIAPIKey`, `xaiAPIKey`, …) live in
 * `:core`'s `SharedKeys`.
 */
object VoiceSharedKeys {
    /** Voice engine for new calls. Defaults to GPT-Live, including for users upgrading from builds that only had Realtime. */
    val voiceEngine = SharedKey.appStorage("voice-engine", VoiceEngine.gptLive)

    /** The provider a server brokers calls on (Voice Provider). Defaults to OpenAI. */
    val serverVoiceProvider = SharedKey.appStorage("server-voice-provider", ServerVoiceProvider.openAI)

    /** Whether each connected server (by `persistenceID`) offers `POST /api/experimental/voice/session`. */
    val serverVoiceSupportByServer =
        SharedKey.inMemory<Map<String, ServerVoiceSupport>>("server-voice-support", emptyMap())

    /** The voice new calls speak with. A call on an engine that doesn't offer it uses the default instead (`CallVoice.resolved(engine)`). */
    val callVoice = SharedKey.appStorage("voice-call-voice", CallVoice.default)

    /** Settings › Voice › Call Sounds. */
    val callSoundPack = SharedKey.appStorage("call-sound-pack", VoiceCallSoundPack.default)

    /** Settings › Voice › Voice Provider. Automatic by default. */
    val voiceServerChoice = SharedKey.appStorage<VoiceServerChoice>("voice-server", VoiceServerChoice.Automatic)

    /** Settings › Voice › Thinks: this phone alone, or a voice model on the person's own key. */
    val talkWay = SharedKey.appStorage("talk-way", TalkWay.automatic)

    /** The first tap on the wave said what a call is. */
    val talkIntroduced = SharedKey.appStorage("talk-introduced", false)

    /** Settings › Voice › Delegator. Built-in by default. */
    val voiceDelegatorChoice = SharedKey.appStorage<VoiceDelegatorChoice>("voice-delegator-choice", VoiceDelegatorChoice.BuiltIn)

    /** Cached Automatic `"Voice"` delegator session ID per server (`srv_…` → `ses_…`). */
    val voiceDelegatorSessionIDs = SharedKey.fileStorage<Map<String, String>>(
        FileDirectory.Documents,
        "voice-delegator-sessions.json",
        emptyMap(),
    )

    /**
     * Each saved server's last voice models answer, by `persistenceID`. Settings › Voice asks;
     * calls read it to choose automatically.
     */
    val voiceModelsByServer =
        SharedKey.inMemory<Map<String, ServerVoiceModelsAnswer>>("voice-models-by-server", emptyMap())

    /**
     * How many times each server (by `persistenceID`) reconnected: an answer asked before the
     * latest says nothing of the server now.
     */
    val voiceModelsEpochs = SharedKey.inMemory<Map<String, Int>>("voice-models-epochs", emptyMap())

    /**
     * Each server's last rhobear-omni catalog answer (`GET /v1/voice/models`), by
     * `persistenceID`. The engine picker shows RHOBEAR Omni only while the
     * connected server's answer offers it.
     */
    val rhoVoiceModelsByServer =
        SharedKey.inMemory<Map<String, RhoVoiceModelsAnswer>>("rho-voice-models-by-server", emptyMap())

    val rhoVoicesByServer =
        SharedKey.inMemory<Map<String, RhoVoicesAnswer>>("rho-voices-by-server", emptyMap())

    /** Catalog selections, independently scoped to each paired server. */
    val rhoVoiceSelectionByServer = SharedKey.appStorage<Map<String, RhoVoiceSelection>>(
        "rho-voice-selection-by-server",
        emptyMap(),
    )

    /** Reconnect epochs for [rhoVoiceModelsByServer], like [voiceModelsEpochs]. */
    val rhoVoiceModelsEpochs = SharedKey.inMemory<Map<String, Int>>("rho-voice-models-epochs", emptyMap())

    /**
     * Settings › Voice: what hears and what speaks, each computer's own (by `persistenceID`), so a
     * restart or a switch keeps them.
     */
    val voiceMakersByServer = SharedKey.appStorage<Map<String, VoiceMakerPicks>>("voice-makers-by-server", emptyMap())

    /** The phone's voice Listen reads with, by its engine's name for it. Null: the one Android uses for the language. */
    val listenVoice = SharedKey.appStorage<String?>("listen-voice", null)

    /** How fast Listen reads: one of [ListenPlace.speeds]. */
    val listenSpeed = SharedKey.appStorage("listen-speed", 1f)

    /** Every finished answer in the session in front is read by itself. */
    val readsAnswersAloud = SharedKey.appStorage("listen-reads-answers", false)

    /** Settings › Voice › Takes turns, for the next call. */
    val voiceTurns = SharedKey.appStorage("voice-turns", VoiceTurns())

    /** Phone-local voice transcripts keyed by `serverID:sessionID`. */
    val voiceTranscripts = SharedKey.fileStorage<Map<String, VoiceTranscriptRecord>>(
        FileDirectory.Documents,
        "voice-transcripts.json",
        emptyMap(),
    )
}
