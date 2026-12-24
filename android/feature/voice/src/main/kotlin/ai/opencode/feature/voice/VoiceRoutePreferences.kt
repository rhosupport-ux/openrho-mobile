package ai.opencode.feature.voice

import ai.opencode.core.features.LaunchFeatures
import ai.opencode.core.sharing.Shared
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.server.OpenCodeServer

/**
 * Shared settings read by Home's call entry points, without loading a session. Holds the `@Shared`
 * references; views that must follow a change collect their `flow`s. Equality is by reference
 * identity (`Shared`).
 */
data class VoiceRoutePreferences(
    val enabled: Shared<Boolean> = shared(SharedKeys.voiceModeEnabled),
    val engine: Shared<VoiceEngine> = shared(VoiceSharedKeys.voiceEngine),
    val openAIKey: Shared<String?> = shared(SharedKeys.openAIAPIKey),
    val xaiKey: Shared<String?> = shared(SharedKeys.xaiAPIKey),
    val provider: Shared<ServerVoiceProvider> = shared(VoiceSharedKeys.serverVoiceProvider),
    val voiceServer: Shared<VoiceServerChoice> = shared(VoiceSharedKeys.voiceServerChoice),
    val talkWay: Shared<TalkWay> = shared(VoiceSharedKeys.talkWay),
    val support: Shared<Map<String, ServerVoiceSupport>> = shared(VoiceSharedKeys.serverVoiceSupportByServer),
    val voiceModels: Shared<Map<String, ServerVoiceModelsAnswer>> = shared(VoiceSharedKeys.voiceModelsByServer),
    val rhoVoiceModels: Shared<Map<String, RhoVoiceModelsAnswer>> = shared(VoiceSharedKeys.rhoVoiceModelsByServer),
) {
    fun route(server: OpenCodeServer): VoiceRoute {
        val hasOpenAIKey = !(openAIKey.value ?: "").trim().isEmpty()
        if (TalkWay.isFree(talkWay.value, hasPhoneKey = hasOpenAIKey, voiceServer = voiceServer.value)) return VoiceRoute.OnDevice
        if (engine.value == VoiceEngine.rhobearOmni) {
            val models = rhoVoiceModels.value[server.persistenceID]?.models.orEmpty()
            return VoiceRoute.resolve(
                selectedEngine = VoiceEngine.rhobearOmni,
                serverVoiceEnabled = RhoVoiceCatalog.offersOmni(models),
                serverVoiceProvider = ServerVoiceProvider.rhobearOmni,
                serverVoiceSupport = ServerVoiceSupport.supported,
                hasOpenAIKey = false,
                hasXAIKey = false,
                fallsBackToPhoneKey = false,
            )
        }
        val (broker, _) = VoiceBroker.resolve(
            choice = voiceServer.value,
            provider = provider.value,
            connected = server,
            saved = VoiceFeature.savedServers,
            answers = voiceModels.value,
            support = support.value,
            hasOpenAIKey = hasOpenAIKey,
            engine = engine.value,
        )
        return broker.route(
            engine = engine.value,
            support = broker.support(support.value),
            hasOpenAIKey = hasOpenAIKey,
            hasXAIKey = !(xaiKey.value ?: "").trim().isEmpty(),
        )
    }

    fun isAvailable(server: OpenCodeServer): Boolean {
        if (!LaunchFeatures.voiceCalls) return false
        // The lab's scripted call, stand-in servers and lab key (debug builds only).
        if (VoiceLabFlags.isEnabled || VoiceLabFlags.hasStandInServer || VoiceLabFlags.labAPIKey != null) return true
        return enabled.value && route(server).isAvailable
    }
}
