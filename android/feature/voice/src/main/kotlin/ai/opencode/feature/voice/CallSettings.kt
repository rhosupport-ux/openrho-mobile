// OpenRho origin: new file.
package ai.opencode.feature.voice

import ai.opencode.core.sharing.shared
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember

/** A choice in Settings › Voice that a call reads once, as it starts. */
enum class CallSetting { Talk, Provider, Delegator, Model, Voice, Turns }

/**
 * What a call reads once, as it starts: changed while it runs, each counts from the next call. What counts at once (the
 * call's sounds, who reads answers aloud and how fast, who writes dictation down) isn't here.
 */
data class CallSettings(
    val way: TalkWay,
    val engine: VoiceEngine,
    val provider: ServerVoiceProvider,
    val server: VoiceServerChoice,
    val delegator: VoiceDelegatorChoice,
    val voice: CallVoice,
    /** RHOBEAR's own engine: its model and voice, by server. */
    val rho: Map<String, RhoVoiceSelection>,
    val turns: VoiceTurns,
) {
    /** What differs from [started], as far as it changes a call that runs on these. */
    fun changes(started: CallSettings): Set<CallSetting> = buildSet {
        if (way != started.way || engine != started.engine) add(CallSetting.Talk)
        if (way == TalkWay.free && started.way == TalkWay.free) return@buildSet
        if (provider != started.provider || server != started.server) add(CallSetting.Provider)
        if (delegator != started.delegator) add(CallSetting.Delegator)
        if (engine == VoiceEngine.rhobearOmni) {
            if (rho.mapValues { it.value.modelID } != started.rho.mapValues { it.value.modelID }) add(CallSetting.Model)
            if (rho.mapValues { it.value.voiceID } != started.rho.mapValues { it.value.voiceID }) add(CallSetting.Voice)
        } else if (voice != started.voice) {
            add(CallSetting.Voice)
        }
        if (engine == VoiceEngine.realtime && turns != started.turns) add(CallSetting.Turns)
    }

    companion object {
        fun now() = CallSettings(
            way = shared(VoiceSharedKeys.talkWay).value,
            engine = shared(VoiceSharedKeys.voiceEngine).value,
            provider = shared(VoiceSharedKeys.serverVoiceProvider).value,
            server = shared(VoiceSharedKeys.voiceServerChoice).value,
            delegator = shared(VoiceSharedKeys.voiceDelegatorChoice).value,
            voice = shared(VoiceSharedKeys.callVoice).value,
            rho = shared(VoiceSharedKeys.rhoVoiceSelectionByServer).value,
            turns = shared(VoiceSharedKeys.voiceTurns).value,
        )
    }
}

/** What was changed since the running call started and waits for the next one. Empty with no call. */
@Composable
fun rememberWaitingCallSettings(): Set<CallSetting> {
    val started = FloatingCallCenter.shared.callSettings ?: return emptySet()
    val way by remember { shared(VoiceSharedKeys.talkWay).flow }.collectAsState()
    val engine by remember { shared(VoiceSharedKeys.voiceEngine).flow }.collectAsState()
    val provider by remember { shared(VoiceSharedKeys.serverVoiceProvider).flow }.collectAsState()
    val server by remember { shared(VoiceSharedKeys.voiceServerChoice).flow }.collectAsState()
    val delegator by remember { shared(VoiceSharedKeys.voiceDelegatorChoice).flow }.collectAsState()
    val voice by remember { shared(VoiceSharedKeys.callVoice).flow }.collectAsState()
    val rho by remember { shared(VoiceSharedKeys.rhoVoiceSelectionByServer).flow }.collectAsState()
    val turns by remember { shared(VoiceSharedKeys.voiceTurns).flow }.collectAsState()
    return CallSettings(way, engine, provider, server, delegator, voice, rho, turns).changes(started)
}
