package ai.opencode.feature.settings

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.Dependency
import ai.opencode.core.log.AppLog
import ai.opencode.core.experiments.ExperimentalFeature
import ai.opencode.core.experiments.key
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.core.strings.localized
import ai.opencode.feature.voice.CallVoice
import ai.opencode.feature.voice.ComputerSpeechClient
import ai.opencode.feature.voice.ListenClient
import ai.opencode.feature.voice.ListenVoice
import ai.opencode.feature.voice.RealtimePreflightClient
import ai.opencode.feature.voice.RealtimePreflightError
import ai.opencode.feature.voice.RhoVoiceCatalog
import ai.opencode.feature.voice.RhoVoiceCatalogClient
import ai.opencode.feature.voice.RhoVoiceModelsAnswer
import ai.opencode.feature.voice.RhoVoiceModelsCache
import ai.opencode.feature.voice.RhoVoiceSelection
import ai.opencode.feature.voice.RhoVoiceSelectionResolver
import ai.opencode.feature.voice.RhoVoicesAnswer
import ai.opencode.feature.voice.ServerVoiceClient
import ai.opencode.feature.voice.ServerVoiceModelsAnswer
import ai.opencode.feature.voice.ServerVoiceProvider
import ai.opencode.feature.voice.ServerVoiceSupport
import ai.opencode.feature.voice.SpeechClient
import ai.opencode.feature.voice.VoiceCallSoundPack
import ai.opencode.feature.voice.VoiceDelegatorChoice
import ai.opencode.feature.voice.FreeTalkClient
import ai.opencode.feature.voice.TalkWay
import ai.opencode.feature.voice.VoiceEngine
import ai.opencode.feature.voice.VoiceKeyFingerprint
import ai.opencode.feature.voice.VoiceKeySource
import ai.opencode.feature.voice.VoiceMaker
import ai.opencode.feature.voice.VoiceMakerModelsAnswer
import ai.opencode.feature.voice.VoiceMakerPart
import ai.opencode.feature.voice.VoiceMakerPick
import ai.opencode.feature.voice.VoiceMakerPicks
import ai.opencode.feature.voice.VoiceMakerSample
import ai.opencode.feature.voice.VoiceMakerSay
import ai.opencode.feature.voice.VoiceMakerVoice
import ai.opencode.feature.voice.VoiceMakerVoicesAnswer
import ai.opencode.feature.voice.VoiceMakerWire
import ai.opencode.feature.voice.VoiceMakersAnswer
import ai.opencode.feature.voice.VoiceModelsCache
import ai.opencode.feature.voice.VoiceOpenURLClient
import ai.opencode.feature.voice.VoicePreviewClient
import ai.opencode.feature.voice.VoicePreviewError
import ai.opencode.feature.voice.VoiceProvider
import ai.opencode.feature.voice.VoiceRoute
import ai.opencode.feature.voice.VoiceServerChoice
import ai.opencode.feature.voice.VoiceSharedKeys
import ai.opencode.feature.voice.VoiceSpeechRequest
import ai.opencode.feature.voice.VoiceTurns
import ai.opencode.feature.voice.voiceFailureDisplayText
import ai.opencode.server.CachedHomeSnapshot
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.isThisPhone
import ai.opencode.server.model.OpenCodeSession
import kotlinx.coroutines.CancellationException
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import kotlin.time.Duration.Companion.milliseconds

/**
 * The shared values are read live through [shared]; the reducer writes them only when they change.
 */
class VoiceSettingsFeature : Reducer<VoiceSettingsFeature.State, VoiceSettingsFeature.Action> {
    data class State(
        /** The server calls start from; the last one used when null. */
        val server: OpenCodeServer? = null,
        /** The connected server's sessions, for the Delegator page's pick (Home's, else its own load). */
        val sessions: List<OpenCodeSession> = emptyList(),
        val isEditingKey: Boolean = false,
        val revealsKey: Boolean = false,
        val isCheckingKey: Boolean = false,
        val keyVerificationError: String? = null,
        val previewingVoice: CallVoice? = null,
        val previewError: String? = null,
        val listenVoices: List<ListenVoice> = emptyList(),
        /** The computer's makers, as it last answered. */
        val makersAnswer: VoiceMakersAnswer = VoiceMakersAnswer.NoAnswer,
        /** Each maker's models, as it last answered, by maker. */
        val makerModels: Map<String, VoiceMakerModelsAnswer> = emptyMap(),
        /** Each model's voices, by "maker|model". */
        val makerVoices: Map<String, VoiceMakerVoicesAnswer> = emptyMap(),
        /** The sample playing now, by "maker|model|voice": a second tap stops it. */
        val previewingMakerVoice: String? = null,
        val makerSampleError: String? = null,
    ) {
        val serverVoiceSupportByServer: Map<String, ServerVoiceSupport> get() = shared(VoiceSharedKeys.serverVoiceSupportByServer).value
        val savedServer: OpenCodeServer? get() = shared(ServerSharedKeys.savedServer).value
        val savedServers: List<OpenCodeServer> get() = shared(ServerSharedKeys.savedServers).value.filterNot { it.isThisPhone }
        val cachedHomeSnapshots: Map<String, CachedHomeSnapshot> get() = shared(ServerSharedKeys.cachedHomeSnapshots).value
        val voiceSessionDelegatorExperiment: Boolean get() = shared(ExperimentalFeature.voiceSessionDelegator.key).value
        val voiceDelegatorChoice: VoiceDelegatorChoice get() = shared(VoiceSharedKeys.voiceDelegatorChoice).value
        /** Each saved server's voice models, the connected one's too, by `persistenceID`, as it last answered. */
        val voiceModelsByServer: Map<String, ServerVoiceModelsAnswer> get() = shared(VoiceSharedKeys.voiceModelsByServer).value
        /** Each server's rhobear-omni catalog answer, by `persistenceID`, as it last answered. */
        val rhoVoiceModelsByServer: Map<String, RhoVoiceModelsAnswer> get() = shared(VoiceSharedKeys.rhoVoiceModelsByServer).value
        val rhoVoicesByServer: Map<String, RhoVoicesAnswer> get() = shared(VoiceSharedKeys.rhoVoicesByServer).value
        val rhoVoiceSelectionByServer: Map<String, RhoVoiceSelection> get() = shared(VoiceSharedKeys.rhoVoiceSelectionByServer).value
        val rhoVoiceSelection: RhoVoiceSelection get() = connectedServer?.let { RhoVoiceSelectionResolver.effective(it.persistenceID) } ?: RhoVoiceSelection()
        val availableRhoModels get() = connectedServer?.let { server ->
            rhoVoiceModelsByServer[server.persistenceID]?.models?.filter { it.available }
        }.orEmpty()
        val availableRhoVoices get() = connectedServer?.let { server ->
            rhoVoicesByServer[server.persistenceID]?.voices?.filter { it.available }
        }.orEmpty()
        val selectedRhoModel get() = availableRhoModels.firstOrNull { it.id == rhoVoiceSelection.modelID }
        val selectedRhoVoice get() = availableRhoVoices.firstOrNull { it.id == rhoVoiceSelection.voiceID }

        /**
         * The engine picker shows RHOBEAR Omni only while the connected
         * server's catalog answer offers it to this account. Unknown and
         * offline both hide it: availability is never invented.
         */
        val rhoOmniAvailable: Boolean
            get() {
                val server = connectedServer ?: return false
                val answer = rhoVoiceModelsByServer[server.persistenceID] as? RhoVoiceModelsAnswer.Listed ?: return false
                return RhoVoiceCatalog.offersOmni(answer.models)
            }
        val callSoundPack: VoiceCallSoundPack get() = shared(VoiceSharedKeys.callSoundPack).value
        val serverVoiceProvider: ServerVoiceProvider get() = shared(VoiceSharedKeys.serverVoiceProvider).value
        val voiceServer: VoiceServerChoice get() = shared(VoiceSharedKeys.voiceServerChoice).value
        val voiceModeEnabled: Boolean get() = shared(SharedKeys.voiceModeEnabled).value
        val voiceEngine: VoiceEngine get() = shared(VoiceSharedKeys.voiceEngine).value
        val talkWay: TalkWay get() = shared(VoiceSharedKeys.talkWay).value

        /** Whether this phone alone is offered beside the voice models. */
        val offersFreeTalk: Boolean get() = dependency(FreeTalkClient).isOffered()
        val talksFree: Boolean get() = TalkWay.isFree(talkWay, hasPhoneKey = hasOpenAIKey, voiceServer = voiceServer)
        val callVoice: CallVoice get() = shared(VoiceSharedKeys.callVoice).value
        val raiseToTalk: Boolean get() = shared(SharedKeys.raiseToTalk).value
        val openAIAPIKey: String? get() = shared(SharedKeys.openAIAPIKey).value
        val xaiAPIKey: String? get() = shared(SharedKeys.xaiAPIKey).value
        val verifiedKeyFingerprint: String? get() = shared(SharedKeys.verifiedVoiceKeyFingerprint).value
        val voiceMakersByServer: Map<String, VoiceMakerPicks> get() = shared(VoiceSharedKeys.voiceMakersByServer).value

        /** What the person picked for [part] on the computer in front. */
        fun makerPick(part: VoiceMakerPart): VoiceMakerPick? {
            val server = connectedServer ?: return null
            return voiceMakersByServer[server.persistenceID]?.get(part)
        }

        /** Whether the computer knows the makers at all: a 404 shows today's page. */
        val showsVoiceMakers: Boolean get() = makersAnswer.showsMakers

        val activeProvider: VoiceProvider get() = voiceEngine.provider
        /** The model alone while Voice Provider names who runs it. */
        val modelRowValue: String get() = if (showsProviderRow) voiceEngine.title else voiceEngine.providerModelTitle

        /**
         * The Voice Provider row stands in for the key row. Grok always uses this phone's xAI key, and
         * RHOBEAR Omni the RHOBEAR account, so neither shows a computer's.
         */
        val showsProviderRow: Boolean get() = voiceEngine != VoiceEngine.grok && voiceEngine != VoiceEngine.rhobearOmni

        val serverVoiceSupport: ServerVoiceSupport get() = broker.support(serverVoiceSupportByServer)

        val route: VoiceRoute
            get() = if (voiceEngine == VoiceEngine.rhobearOmni) {
                VoiceRoute.resolve(
                    selectedEngine = voiceEngine,
                    serverVoiceEnabled = rhoOmniAvailable,
                    serverVoiceProvider = ServerVoiceProvider.rhobearOmni,
                    serverVoiceSupport = ServerVoiceSupport.unknown,
                    hasOpenAIKey = false,
                    hasXAIKey = false,
                    fallsBackToPhoneKey = false,
                )
            } else {
                broker.route(
                    engine = voiceEngine,
                    support = serverVoiceSupport,
                    hasOpenAIKey = hasOpenAIKey,
                    hasXAIKey = !xaiAPIKey.orEmpty().trim().isEmpty(),
                )
            }

        val keyRowTitle: String get() = keySource.rowTitle

        val activeAPIKey: String get() = voiceEngine.apiKey(openAIAPIKey, xaiAPIKey).orEmpty().trim()

        val isActiveKeyVerified: Boolean
            get() = voiceEngine.hasVerifiedAPIKey(openAIAPIKey, xaiAPIKey, verifiedKeyFingerprint)

        val keyStatus: VoiceKeyStatus
            get() {
                when (val source = keySource) {
                    is VoiceKeySource.Server -> return VoiceKeyStatus.OnServer(source.providerName)
                    VoiceKeySource.OpenCode -> return VoiceKeyStatus.OnServer(localized(R.string.settings_voice_key_signed_in))
                    VoiceKeySource.Rhobear -> return VoiceKeyStatus.OnServer("RHOBEAR")
                    is VoiceKeySource.Phone -> Unit
                }
                if (activeAPIKey.isEmpty()) return VoiceKeyStatus.Missing
                if (isCheckingKey) return VoiceKeyStatus.Checking
                keyVerificationError?.let { return VoiceKeyStatus.Invalid(it) }
                if (isActiveKeyVerified) return VoiceKeyStatus.Verified
                return VoiceKeyStatus.Saved
            }

        val keyBadgeTitle: String get() = keyStatus.badgeTitle
        val canPreviewVoices: Boolean get() = activeAPIKey.isNotEmpty()
        val previewDisabledHint: String?
            get() = if (canPreviewVoices) null else localized(R.string.settings_voice_preview_disabled_hint, activeProvider.displayName)
    }

    sealed interface Action {
        data object Task : Action
        data class VoiceModeEnabledChanged(val on: Boolean) : Action
        data class VoiceEngineChanged(val engine: VoiceEngine) : Action
        data class TalkWaySelected(val way: TalkWay) : Action
        data object RouteChanged : Action
        data object KeyRowTapped : Action
        data class ApiKeyEdited(val value: String) : Action
        data object ToggleRevealKeyTapped : Action
        data object VerifyKeyTapped : Action
        data class KeyVerificationFinished(val key: String, val model: String, val result: Result<String>) : Action
        data class CallVoiceSelected(val voice: CallVoice) : Action
        data class PreviewVoiceTapped(val voice: CallVoice) : Action
        data class VoicePreviewFinished(val voice: CallVoice) : Action
        data class VoicePreviewFailed(val voice: CallVoice) : Action
        data object VoicePickerDisappeared : Action
        data class RaiseToTalkChanged(val on: Boolean) : Action
        data object ListenPickerAppeared : Action
        data class ListenVoicesLoaded(val voices: List<ListenVoice>) : Action
        /** Picks the voice Listen reads with, and plays it. */
        data class ListenVoiceTapped(val id: String?, val sample: String) : Action
        data object ListenPickerDisappeared : Action
        /** Takes turns, for the next call. */
        data class TurnsChanged(val turns: VoiceTurns) : Action
        /** How fast Listen reads. */
        data class ListenSpeedPicked(val speed: Float) : Action
        data class ReadsAnswersAloudChanged(val isOn: Boolean) : Action
        data class CallSoundPackSelected(val pack: VoiceCallSoundPack) : Action
        data object ProviderPageAppeared : Action
        data class VoiceModelsLoaded(val serverID: String, val asked: Int, val answer: ServerVoiceModelsAnswer) : Action
        data class RhoVoiceModelsLoaded(val serverID: String, val asked: Int, val answer: RhoVoiceModelsAnswer) : Action
        data class RhoVoicesLoaded(val serverID: String, val asked: Int, val answer: RhoVoicesAnswer) : Action
        data class RhoVoiceModelSelected(val serverID: String, val modelID: String?) : Action
        data class RhoVoiceSelected(val serverID: String, val voiceID: String?) : Action
        data class VoiceDelegatorChoiceChanged(val choice: VoiceDelegatorChoice) : Action
        data object DelegatorPageAppeared : Action
        data class DelegatorSessionsLoaded(val sessions: List<OpenCodeSession>) : Action
        data object MakersAsked : Action
        data class MakersLoaded(val answer: VoiceMakersAnswer) : Action
        data class MakerModelsAsked(val maker: String) : Action
        data class MakerModelsLoaded(val maker: String, val answer: VoiceMakerModelsAnswer) : Action
        data class MakerVoicesAsked(val maker: String, val model: String) : Action
        data class MakerVoicesLoaded(val maker: String, val model: String, val answer: VoiceMakerVoicesAnswer) : Action
        data class MakerChoiceMade(val part: VoiceMakerPart, val pick: VoiceMakerPick) : Action
        data class MakerChoiceCleared(val part: VoiceMakerPart) : Action
        data class MakerSampleTapped(val maker: VoiceMaker, val model: String, val voice: VoiceMakerVoice) : Action
        data object MakerSampleFinished : Action
        data class MakerSampleFailed(val why: String) : Action
        data object MakerSampleStopped : Action
        data class MakerKeyPageOpened(val address: String) : Action
    }

    internal sealed interface CancelID {
        data object VerifyKey : CancelID
        data object VoicePreview : CancelID
        data class VoiceModels(val serverID: String) : CancelID
        data class RhoVoiceModels(val serverID: String) : CancelID
        data class RhoVoices(val serverID: String) : CancelID
        data object DelegatorSessions : CancelID
        data object Makers : CancelID
        data class MakerModels(val maker: String) : CancelID
        data class MakerVoices(val key: String) : CancelID
        data object MakerSample : CancelID
    }

    companion object {
        /** Listen's owner and reply while the Read Aloud page plays a voice. */
        internal const val LISTEN_SAMPLE = "listen-voice-sample"
        private const val GOOGLE_KEY = "AIza"

        /** Chat providers whose keys also start with "sk-" and have no voice here. */
        private val CHAT_KEYS = mapOf("sk-ant-" to "Anthropic", "sk-or-" to "OpenRouter")
        private val KEY_STARTS = mapOf("sk-" to VoiceProvider.openAI, "xai-" to VoiceProvider.xAI)
    }

    private val clock by Dependency(Clock)
    private val realtimePreflight by Dependency(RealtimePreflightClient)
    private val voicePreview by Dependency(VoicePreviewClient)
    private val speech by Dependency(SpeechClient)
    private val listen by Dependency(ListenClient)
    internal val serverVoice by Dependency(ServerVoiceClient)
    internal val rhoVoiceCatalog by Dependency(RhoVoiceCatalogClient)
    private val openCodeClient by Dependency(OpenCodeClient)
    private val computerSpeech by Dependency(ComputerSpeechClient)
    private val openURL by Dependency(VoiceOpenURLClient)

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        Action.Task -> {
            val voiceServers = checkVoiceServers(listOfNotNull(state.connectedServer))
            val rhoCatalog = checkRhoCatalog(listOfNotNull(state.connectedServer))
            val checks = Effect.merge(voiceServers, rhoCatalog)
            if (!state.voiceModeEnabled || !state.keySource.isPhoneKey) {
                Reduced(state, checks)
            } else {
                val verified = verifyCurrentKey(state, debounce = true)
                Reduced(verified.state, Effect.merge(checks, verified.effect))
            }
        }
        is Action.VoiceModeEnabledChanged -> {
            shared(SharedKeys.voiceModeEnabled).set(action.on)
            if (!action.on) {
                val next = state.copy(isEditingKey = false, revealsKey = false, isCheckingKey = false, keyVerificationError = null)
                val stopped = stopPreview(next)
                Reduced(stopped.state, Effect.merge(Effect.cancel(CancelID.VerifyKey), stopped.effect))
            } else if (!state.keySource.isPhoneKey) {
                Reduced(state)
            } else {
                verifyCurrentKey(state, debounce = true)
            }
        }
        is Action.TalkWaySelected -> {
            if (state.talkWay != action.way) shared(VoiceSharedKeys.talkWay).set(action.way)
            Reduced(state)
        }

        is Action.VoiceEngineChanged -> {
            shared(SharedKeys.voiceEngineMigratedToGPTLive).set(true)
            val previousProvider = state.activeProvider
            shared(VoiceSharedKeys.voiceEngine).set(action.engine)
            var next = state
            if (previousProvider != action.engine.provider) next = next.copy(revealsKey = false)
            next = next.copy(isCheckingKey = false, keyVerificationError = null, previewError = null)
            val stopped = stopPreview(next)
            if (!stopped.state.voiceModeEnabled || !stopped.state.keySource.isPhoneKey) {
                Reduced(stopped.state, Effect.merge(Effect.cancel(CancelID.VerifyKey), stopped.effect))
            } else {
                val verified = verifyCurrentKey(stopped.state, debounce = true)
                Reduced(verified.state, Effect.merge(stopped.effect, verified.effect))
            }
        }
        Action.RouteChanged ->
            if (!state.keySource.isPhoneKey) {
                Reduced(
                    state.copy(isEditingKey = false, revealsKey = false, isCheckingKey = false, keyVerificationError = null),
                    Effect.cancel(CancelID.VerifyKey),
                )
            } else {
                Reduced(state)
            }
        Action.KeyRowTapped ->
            if (!state.keySource.isPhoneKey) {
                Reduced(state)
            } else {
                val editing = !state.isEditingKey
                Reduced(state.copy(isEditingKey = editing, revealsKey = if (editing) state.revealsKey else false))
            }
        is Action.ApiKeyEdited -> apiKeyEdited(state, action.value)
        Action.ToggleRevealKeyTapped -> Reduced(state.copy(revealsKey = !state.revealsKey))
        Action.VerifyKeyTapped ->
            if (state.activeAPIKey.isEmpty() || state.isCheckingKey) {
                Reduced(state)
            } else {
                verifyCurrentKey(state, debounce = false)
            }
        is Action.KeyVerificationFinished ->
            if (state.activeAPIKey != action.key || state.voiceEngine.modelID != action.model) {
                Reduced(state)
            } else {
                action.result.fold(
                    onSuccess = { fingerprint ->
                        shared(SharedKeys.verifiedVoiceKeyFingerprint).set(fingerprint)
                        Reduced(state.copy(isCheckingKey = false, keyVerificationError = null))
                    },
                    onFailure = { error -> Reduced(state.copy(isCheckingKey = false, keyVerificationError = error.message?.let { voiceFailureDisplayText(it) })) },
                )
            }
        is Action.CallVoiceSelected -> {
            if (state.callVoice != action.voice) shared(VoiceSharedKeys.callVoice).set(action.voice)
            Reduced(state)
        }
        is Action.PreviewVoiceTapped -> previewVoice(state, action.voice)
        is Action.VoicePreviewFinished ->
            Reduced(if (state.previewingVoice == action.voice) state.copy(previewingVoice = null) else state)
        is Action.VoicePreviewFailed -> Reduced(
            state.copy(
                previewingVoice = if (state.previewingVoice == action.voice) null else state.previewingVoice,
                previewError = VoicePreviewError.Failed.errorDescription,
            ),
        )
        Action.VoicePickerDisappeared -> stopPreview(state.copy(previewError = null))
        is Action.RaiseToTalkChanged -> {
            if (state.raiseToTalk != action.on) shared(SharedKeys.raiseToTalk).set(action.on)
            Reduced(state)
        }
        Action.ListenPickerAppeared -> {
            val speech = speech
            Reduced(state, Effect.run { send -> send(Action.ListenVoicesLoaded(speech.voices())) })
        }
        is Action.ListenVoicesLoaded -> Reduced(state.copy(listenVoices = action.voices))
        is Action.ListenVoiceTapped -> {
            val picked = shared(VoiceSharedKeys.listenVoice)
            if (picked.value != action.id) picked.set(action.id)
            val listen = listen
            Reduced(state, Effect.run {
                listen.stop(LISTEN_SAMPLE)
                listen.toggle(LISTEN_SAMPLE, LISTEN_SAMPLE, listOf(action.sample))
            })
        }
        Action.ListenPickerDisappeared -> {
            val listen = listen
            Reduced(state, Effect.run { listen.stop(LISTEN_SAMPLE) })
        }
        is Action.TurnsChanged -> {
            val turns = shared(VoiceSharedKeys.voiceTurns)
            if (turns.value != action.turns) turns.set(action.turns)
            Reduced(state)
        }
        is Action.ListenSpeedPicked -> {
            val speed = shared(VoiceSharedKeys.listenSpeed)
            if (speed.value != action.speed) speed.set(action.speed)
            Reduced(state)
        }
        is Action.ReadsAnswersAloudChanged -> {
            shared(VoiceSharedKeys.readsAnswersAloud).set(action.isOn)
            Reduced(state)
        }
        is Action.CallSoundPackSelected -> {
            if (state.callSoundPack != action.pack) shared(VoiceSharedKeys.callSoundPack).set(action.pack)
            Reduced(state)
        }
        Action.ProviderPageAppeared -> Reduced(state, checkVoiceServers(state.otherSavedServers))
        is Action.VoiceModelsLoaded -> {
            VoiceModelsCache.record(action.answer, action.serverID, action.asked)
            Reduced(state)
        }
        is Action.RhoVoiceModelsLoaded -> {
            RhoVoiceModelsCache.record(action.answer, action.serverID, action.asked)
            Reduced(state)
        }
        is Action.RhoVoicesLoaded -> {
            RhoVoiceModelsCache.recordVoices(action.answer, action.serverID, action.asked)
            Reduced(state)
        }
        is Action.RhoVoiceModelSelected -> {
            val valid = action.modelID == null || state.availableRhoModels.any { it.id == action.modelID }
            if (valid && state.connectedServer?.persistenceID == action.serverID) {
                shared(VoiceSharedKeys.rhoVoiceSelectionByServer).update {
                    it + (action.serverID to (it[action.serverID] ?: RhoVoiceSelection()).copy(modelID = action.modelID))
                }
            }
            Reduced(state)
        }
        is Action.RhoVoiceSelected -> {
            val valid = action.voiceID == null || state.availableRhoVoices.any { it.id == action.voiceID }
            if (valid && state.connectedServer?.persistenceID == action.serverID) {
                shared(VoiceSharedKeys.rhoVoiceSelectionByServer).update {
                    it + (action.serverID to (it[action.serverID] ?: RhoVoiceSelection()).copy(voiceID = action.voiceID))
                }
            }
            Reduced(state)
        }
        is Action.VoiceDelegatorChoiceChanged -> {
            if (state.voiceDelegatorChoice != action.choice) shared(VoiceSharedKeys.voiceDelegatorChoice).set(action.choice)
            Reduced(state)
        }
        Action.DelegatorPageAppeared -> {
            val server = state.connectedServer
            if (server == null) {
                Reduced(state)
            } else {
                val client = openCodeClient
                Reduced(
                    state,
                    Effect.run<Action> { send ->
                        val snapshot = try {
                            client.homeSnapshot(server)
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (_: Exception) {
                            return@run
                        }
                        send(Action.DelegatorSessionsLoaded(snapshot.sessions))
                    }.cancellable(CancelID.DelegatorSessions, cancelInFlight = true),
                )
            }
        }
        is Action.DelegatorSessionsLoaded -> Reduced(state.copy(sessions = action.sessions))
        Action.MakersAsked -> askMakers(state)
        is Action.MakersLoaded -> Reduced(state.copy(makersAnswer = action.answer))
        is Action.MakerModelsAsked -> {
            val server = state.connectedServer
            if (server == null) {
                Reduced(state)
            } else {
                val client = computerSpeech
                Reduced(
                    state,
                    Effect.run<Action> { send -> send(Action.MakerModelsLoaded(action.maker, client.models(server, action.maker))) }
                        .cancellable(CancelID.MakerModels(action.maker), cancelInFlight = true),
                )
            }
        }
        is Action.MakerModelsLoaded -> Reduced(state.copy(makerModels = state.makerModels + (action.maker to action.answer)))
        is Action.MakerVoicesAsked -> {
            val server = state.connectedServer
            if (server == null) {
                Reduced(state)
            } else {
                val client = computerSpeech
                val key = VoiceMakerSample.key(action.maker, action.model, "")
                Reduced(
                    state,
                    Effect.run<Action> { send -> send(Action.MakerVoicesLoaded(action.maker, action.model, client.voices(server, action.maker, action.model))) }
                        .cancellable(CancelID.MakerVoices(key), cancelInFlight = true),
                )
            }
        }
        is Action.MakerVoicesLoaded -> Reduced(
            state.copy(makerVoices = state.makerVoices + (VoiceMakerSample.key(action.maker, action.model, "") to action.answer)),
        )
        is Action.MakerChoiceMade -> {
            val server = state.connectedServer
            if (server == null) {
                Reduced(state)
            } else {
                shared(VoiceSharedKeys.voiceMakersByServer).update { picks ->
                    val forServer = picks[server.persistenceID] ?: VoiceMakerPicks()
                    picks + (server.persistenceID to forServer.with(action.part, action.pick))
                }
                stopMakerSample(state.copy(makerSampleError = null))
            }
        }
        is Action.MakerChoiceCleared -> {
            val server = state.connectedServer
            if (server == null) {
                Reduced(state)
            } else {
                shared(VoiceSharedKeys.voiceMakersByServer).update { picks ->
                    val forServer = picks[server.persistenceID] ?: return@update picks
                    val cleared = forServer.with(action.part, null)
                    if (cleared.isEmpty) picks - server.persistenceID else picks + (server.persistenceID to cleared)
                }
                stopMakerSample(state)
            }
        }
        is Action.MakerSampleTapped -> makerSampleTapped(state, action)
        Action.MakerSampleFinished -> Reduced(state.copy(previewingMakerVoice = null))
        is Action.MakerSampleFailed -> Reduced(state.copy(previewingMakerVoice = null, makerSampleError = action.why))
        Action.MakerSampleStopped -> stopMakerSample(state.copy(makerSampleError = null))
        is Action.MakerKeyPageOpened -> {
            val address = action.address.toHttpUrlOrNull()
            if (address == null || (address.scheme != "https" && address.scheme != "http")) {
                Reduced(state)
            } else {
                val opener = openURL
                Reduced(state, Effect.run { opener.open(action.address) })
            }
        }
    }

    private fun askMakers(state: State): Reduced<State, Action> {
        val server = state.connectedServer ?: return Reduced(state)
        val client = computerSpeech
        return Reduced(
            state,
            Effect.run<Action> { send -> send(Action.MakersLoaded(client.makers(server))) }
                .cancellable(CancelID.Makers, cancelInFlight = true),
        )
    }

    private fun stopMakerSample(state: State): Reduced<State, Action> {
        if (state.previewingMakerVoice == null) return Reduced(state)
        val client = computerSpeech
        return Reduced(
            state.copy(previewingMakerVoice = null),
            Effect.merge(Effect.cancel(CancelID.MakerSample), Effect.run { client.stop() }),
        )
    }

    private fun makerSampleTapped(state: State, action: Action.MakerSampleTapped): Reduced<State, Action> {
        val server = state.connectedServer ?: return Reduced(state)
        val key = VoiceMakerSample.key(action.maker.id, action.model, action.voice.id)
        if (state.previewingMakerVoice == key) return stopMakerSample(state)
        val client = computerSpeech
        val sample = action.voice.sample
        return Reduced(
            state.copy(previewingMakerVoice = key, makerSampleError = null),
            Effect.run<Action> { send ->
                try {
                    val clip = if (sample != null) {
                        client.sample(sample)
                    } else {
                        client.speak(server, VoiceSpeechRequest(action.maker.id, action.model, action.voice.id, VoiceMakerWire.sampleText))
                    }
                    client.play(clip)
                    send(Action.MakerSampleFinished)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: Exception) {
                    AppLog.voice.error("Voice maker sample failed: ${error::class.java.simpleName}")
                    send(Action.MakerSampleFailed(VoiceMakerSay.why(error, action.maker.name)))
                }
            }.cancellable(CancelID.MakerSample, cancelInFlight = true),
        )
    }

    private fun apiKeyEdited(state: State, rawValue: String): Reduced<State, Action> {
        // The selected model's provider: Your OpenAI Account edits it while a server takes calls too.
        val trimmed = rawValue.trim()
        val saved = trimmed.ifEmpty { null }
        if (trimmed.startsWith(GOOGLE_KEY)) {
            val refusal = localized(R.string.settings_voice_page_key_google)
            return Reduced(state.copy(isCheckingKey = false, keyVerificationError = refusal), Effect.cancel(CancelID.VerifyKey))
        }
        CHAT_KEYS.entries.firstOrNull { trimmed.startsWith(it.key) }?.let { (_, name) ->
            // Typed rather than pasted, its first letters were kept as an OpenAI key.
            if (state.openAIAPIKey?.let(trimmed::startsWith) == true) shared(SharedKeys.openAIAPIKey).set(null)
            val refusal = localized(R.string.settings_voice_page_key_chat, name)
            return Reduced(state.copy(isCheckingKey = false, keyVerificationError = refusal), Effect.cancel(CancelID.VerifyKey))
        }
        // One field for every key: it says whose it is, and calls move to that maker's model.
        val owner = KEY_STARTS.entries.firstOrNull { trimmed.startsWith(it.key) }?.value
        if (owner != null && owner != state.activeProvider) {
            // Typed rather than pasted, its first letters went to the other maker's key.
            if (state.activeProvider == VoiceProvider.openAI && state.openAIAPIKey?.let(trimmed::startsWith) == true) shared(SharedKeys.openAIAPIKey).set(null)
            if (state.activeProvider == VoiceProvider.xAI && state.xaiAPIKey?.let(trimmed::startsWith) == true) shared(SharedKeys.xaiAPIKey).set(null)
            val moved = reduce(state, Action.VoiceEngineChanged(owner.engines.first()))
            val edited = apiKeyEdited(moved.state, rawValue)
            return Reduced(edited.state, Effect.merge(moved.effect, edited.effect))
        }
        when (state.activeProvider) {
            VoiceProvider.openAI -> if (state.openAIAPIKey != saved) shared(SharedKeys.openAIAPIKey).set(saved)
            VoiceProvider.xAI -> if (state.xaiAPIKey != saved) shared(SharedKeys.xaiAPIKey).set(saved)
            // rhobear-omni has no phone key to edit; its row never shows an editor.
            VoiceProvider.rhobear -> Unit
        }
        val next = state.copy(isCheckingKey = false, keyVerificationError = null, previewError = null)
        if (saved == null) {
            val stopped = stopPreview(next)
            return Reduced(stopped.state, Effect.merge(Effect.cancel(CancelID.VerifyKey), stopped.effect))
        }
        if (!next.voiceModeEnabled) return Reduced(next, Effect.cancel(CancelID.VerifyKey))
        return verifyCurrentKey(next, debounce = true)
    }

    private fun previewVoice(state: State, voice: CallVoice): Reduced<State, Action> {
        if (!state.canPreviewVoices) return Reduced(state)
        if (state.previewingVoice == voice) return stopPreview(state)
        val provider = state.activeProvider
        val apiKey = state.activeAPIKey
        val preview = voicePreview
        return Reduced(
            state.copy(previewingVoice = voice, previewError = null),
            Effect.run<Action> { send ->
                try {
                    preview.play(voice, provider, apiKey)
                    send(Action.VoicePreviewFinished(voice))
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    send(Action.VoicePreviewFailed(voice))
                }
            }.cancellable(CancelID.VoicePreview, cancelInFlight = true),
        )
    }

    private fun stopPreview(state: State): Reduced<State, Action> {
        if (state.previewingVoice == null) return Reduced(state)
        val preview = voicePreview
        return Reduced(
            state.copy(previewingVoice = null),
            Effect.merge(Effect.cancel(CancelID.VoicePreview), Effect.run { preview.stop() }),
        )
    }

    private fun verifyCurrentKey(state: State, debounce: Boolean): Reduced<State, Action> {
        val key = state.activeAPIKey
        val model = state.voiceEngine.modelID
        if (key.isEmpty()) {
            return Reduced(state.copy(isCheckingKey = false, keyVerificationError = null), Effect.cancel(CancelID.VerifyKey))
        }
        val fingerprint = VoiceKeyFingerprint.make(key = key, model = model)
        if (debounce && state.verifiedKeyFingerprint == fingerprint) {
            return Reduced(state.copy(isCheckingKey = false, keyVerificationError = null), Effect.cancel(CancelID.VerifyKey))
        }
        val clock = clock
        val preflight = realtimePreflight
        return Reduced(
            state.copy(isCheckingKey = !debounce, keyVerificationError = null),
            Effect.run<Action> { send ->
                try {
                    if (debounce) clock.sleep(800.milliseconds)
                    preflight.verify(key, model)
                    send(Action.KeyVerificationFinished(key, model, Result.success(fingerprint)))
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: RealtimePreflightError) {
                    send(Action.KeyVerificationFinished(key, model, Result.failure(error)))
                } catch (error: Exception) {
                    send(Action.KeyVerificationFinished(key, model, Result.failure(RealtimePreflightError.Service(error.message.orEmpty()))))
                }
            }.cancellable(CancelID.VerifyKey, cancelInFlight = true),
        )
    }
}
