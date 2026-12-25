package ai.opencode.feature.settings

import ai.opencode.core.motion.MotionRole
import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.observe
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeRadius
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.ThisDevice
import ai.opencode.feature.voice.CallSetting
import ai.opencode.feature.voice.ListenPlace
import ai.opencode.feature.voice.VoiceCallSoundPack
import ai.opencode.feature.voice.VoiceMakerPart
import ai.opencode.feature.voice.TalkWay
import ai.opencode.feature.voice.VoiceEngine
import ai.opencode.feature.voice.VoiceProvider
import ai.opencode.feature.voice.VoiceRoute
import ai.opencode.feature.voice.VoiceSharedKeys
import ai.opencode.feature.voice.VoiceTurns
import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.text.NumberFormat
import kotlin.math.roundToInt

internal enum class VoicePart(@param:DrawableRes val sign: Int, @param:StringRes val title: Int) {
    Hears(R.drawable.voice_hears, R.string.settings_voice_page_hears),
    Thinks(R.drawable.voice_thinks, R.string.settings_voice_page_thinks),
    Speaks(R.drawable.voice_speaks, R.string.settings_voice_page_speaks),
    Turns(R.drawable.voice_turns, R.string.settings_voice_page_turns),
}

/**
 * Settings › Voice: hears you, thinks, speaks, takes turns, in the order a talk goes, each with what
 * it uses now. Under them the picked one's choices, the key, and the calls. It says only what the
 * phone really does.
 */
@Composable
fun VoiceSettingsView(store: SettingsStore) = VoicePage(store, VoicePart.Hears)

@Composable
internal fun VoicePage(store: SettingsStore, first: VoicePart) {
    val voice = rememberVoiceStore(store)
    val state = rememberVoiceState(voice)
    val listenVoice by remember { shared(VoiceSharedKeys.listenVoice).flow }.collectAsState()
    val listenSpeed by remember { shared(VoiceSharedKeys.listenSpeed).flow }.collectAsState()
    val readsAloud by remember { shared(VoiceSharedKeys.readsAnswersAloud).flow }.collectAsState()
    val turns by remember { shared(VoiceSharedKeys.voiceTurns).flow }.collectAsState()
    var part by rememberSaveable { mutableStateOf(first) }
    val settings = { action: HomeSettingsFeature.Action -> store.send(SettingsFeature.Action.Settings(action)) }
    LaunchedEffect(voice) {
        voice.send(VoiceSettingsFeature.Action.Task)
        voice.send(VoiceSettingsFeature.Action.ListenPickerAppeared)
        voice.send(VoiceSettingsFeature.Action.MakersAsked)
    }
    // The server that brokers calls, asked again when it changes.
    val brokerID = state.broker.server?.persistenceID
    LaunchedEffect(brokerID) {
        if (brokerID != null) settings(HomeSettingsFeature.Action.CheckServerVoiceSupport)
    }
    val keySource = state.keySource
    LaunchedEffect(keySource) { voice.send(VoiceSettingsFeature.Action.RouteChanged) }

    // Gemini runs on the computer and has no engine of its own here.
    val engine = if (state.route == VoiceRoute.serverGeminiLive) null else state.voiceEngine
    val freeFooter = stringResource(R.string.settings_voice_page_free_footer)
    val thinks = if (state.talksFree) stringResource(R.string.settings_voice_page_free_value) else engine?.title ?: state.providerCatalog.active.name
    val callVoice = when {
        engine == null || state.talksFree -> null
        engine == VoiceEngine.rhobearOmni -> state.selectedRhoVoice?.let { it.name ?: it.id } ?: stringResource(R.string.settings_sessions_server_default)
        else -> CallVoicePicker.rowValue(state.callVoice, engine)
    }
    val thisDevice = stringResource(if (ThisDevice.isTablet) R.string.settings_voice_page_own_tablet else R.string.settings_voice_page_own_phone)
    val takesTurns = stringResource(
        when {
            engine != VoiceEngine.realtime -> R.string.settings_voice_page_turns_itself
            turns.mode == VoiceTurns.Mode.simple -> R.string.settings_voice_page_simple
            else -> R.string.settings_voice_page_smart
        },
    )
    val hearsFooter = stringResource(R.string.settings_voice_page_hears_footer, thinks)
    val turnsFooter = stringResource(R.string.settings_voice_page_turns_footer)
    val readsFooter = stringResource(R.string.settings_voice_page_read_answers_footer)
    val words = VoicePageWords(
        talk = stringResource(R.string.settings_voice_page_speaks_talk), aloud = stringResource(R.string.settings_voice_page_speaks_aloud),
        key = stringResource(R.string.settings_voice_page_key_header), keyFooter = stringResource(R.string.settings_voice_page_key_footer),
        calls = stringResource(R.string.settings_voice_calls_header),
        whoReads = stringResource(R.string.settings_voice_page_maker_who_reads),
        thisDevice = stringResource(
            if (ThisDevice.isTablet) R.string.settings_voice_page_maker_on_this_tablet else R.string.settings_voice_page_maker_on_this_phone,
        ),
    )

    val hearsPick = state.makerPick(VoiceMakerPart.Hears)
    val hearsWords = if (hearsPick == null) {
        hearsFooter
    } else {
        stringResource(R.string.settings_voice_page_maker_hears_footer_with_pick, hearsPick.makerName, ThisDevice.name)
    }
    val showsMakers = state.showsVoiceMakers
    val aloudFooter = when {
        showsMakers && readsAloud -> stringResource(R.string.settings_voice_page_maker_reads_footer, ThisDevice.name)
        showsMakers -> stringResource(R.string.settings_voice_page_maker_reads_tap_footer)
        readsAloud -> readsFooter
        else -> null
    }
    val freeVoiceFooter = stringResource(R.string.settings_voice_page_maker_free_voice_footer)

    SettingsPageScaffold(title = stringResource(R.string.settings_voice_title), store = store) {
        item(key = "parts") {
            VoiceParts(part, { part = it }) {
                when (it) {
                    VoicePart.Hears -> thisDevice
                    VoicePart.Thinks -> thinks
                    VoicePart.Speaks -> callVoice ?: thisDevice
                    VoicePart.Turns -> takesTurns
                }
            }
        }
        when (part) {
            VoicePart.Hears -> {
                settingsSection(key = "hears", footer = footerText(hearsWords)) {
                    if (state.showsVoiceMakers) {
                        VoiceMakerList(
                            part = VoiceMakerPart.Hears,
                            state = state,
                            voice = voice,
                            onOpenModels = { part, maker -> store.send(SettingsFeature.Action.PagePushed(SettingsPage.VoiceMakerModels(part, maker))) },
                            onOpenKeys = { store.send(SettingsFeature.Action.PagePushed(SettingsPage.Connections)) },
                        )
                    } else {
                        ChoiceRow(thisDevice, stringResource(R.string.settings_voice_page_hears_note), isPicked = true)
                    }
                }
            }
            VoicePart.Thinks -> settingsSection(key = "thinks", footer = footerText(if (state.talksFree) freeFooter else keySource.footer)) { ThinksRows(state, engine, store, voice, settings) }
            VoicePart.Speaks -> {
                // Some voices' licence asks for the name of whoever spoke them.
                val credit = state.selectedRhoVoice?.credit?.takeIf { engine == VoiceEngine.rhobearOmni }
                if (callVoice != null) settingsSection(key = "speaks", header = words.talk, footer = credit?.let { footerText(it) }) {
                    TalkVoiceRows(state, engine, callVoice, store, voice)
                    CallWaitsNote(store, CallSetting.Voice)
                }
                if (!showsMakers) {
                    settingsSection(key = "aloud", header = words.aloud, footer = if (readsAloud) footerText(readsFooter) else null) {
                        ReadsToggle(readsAloud, voice)
                        SettingsDivider()
                        VoiceAndSpeed(thisDevice, listenVoice, state, listenSpeed, store, voice)
                    }
                } else {
                    settingsSection(key = "aloud", header = words.aloud) {
                        ReadsToggle(readsAloud, voice)
                    }
                    settingsSection(key = "who-reads", header = words.whoReads, footer = aloudFooter?.let { footerText(it) }) {
                        VoiceMakerList(
                            part = VoiceMakerPart.Speaks,
                            state = state,
                            voice = voice,
                            onOpenModels = { part, maker -> store.send(SettingsFeature.Action.PagePushed(SettingsPage.VoiceMakerModels(part, maker))) },
                            onOpenKeys = { store.send(SettingsFeature.Action.PagePushed(SettingsPage.Connections)) },
                        )
                    }
                    settingsSection(
                        key = "this-phone",
                        header = words.thisDevice,
                        footer = footerText(freeVoiceFooter),
                    ) {
                        VoiceAndSpeed(thisDevice, listenVoice, state, listenSpeed, store, voice)
                    }
                }
            }
            VoicePart.Turns -> settingsSection(key = "turns", footer = if (engine == VoiceEngine.realtime) footerText(turnsFooter) else null) {
                if (engine == VoiceEngine.realtime) {
                    TurnsRows(turns) { voice.send(VoiceSettingsFeature.Action.TurnsChanged(it)) }
                } else {
                    SettingsRowFrame {
                        SettingsRowText(takesTurns, stringResource(R.string.settings_voice_page_turns_itself_note, thinks), Modifier.weight(1f), summaryLines = 4)
                    }
                    if (engine == VoiceEngine.gptLive) {
                        SettingsDivider()
                        SettingsButtonRow(stringResource(R.string.settings_voice_page_turns_realtime), onClick = { pickEngine(VoiceEngine.realtime, voice, settings) })
                    }
                }
                CallWaitsNote(store, CallSetting.Turns)
            }
        }
        settingsSection(key = "key", header = words.key, footer = footerText(words.keyFooter)) {
            KeyRows(state, store, voice)
            SettingsDivider()
            SettingsRow(stringResource(R.string.settings_voice_page_key_chats), symbol = null, modifier = Modifier.testTag("voice-keys-chats")) {
                store.send(SettingsFeature.Action.PagePushed(SettingsPage.Connections))
            }
        }
        settingsSection(key = "calls", header = words.calls) { CallRows(state, store, voice, settings) }
    }
}

@Composable
private fun ReadsToggle(readsAloud: Boolean, voice: VoiceStore) {
    SettingsToggleRow(
        stringResource(R.string.settings_voice_page_read_answers), readsAloud,
        { voice.send(VoiceSettingsFeature.Action.ReadsAnswersAloudChanged(it)) },
        Modifier.testTag("listen-reads-answers"),
    )
}

@Composable
private fun ColumnScope.VoiceAndSpeed(
    thisDevice: String,
    listenVoice: String?,
    state: VoiceSettingsFeature.State,
    listenSpeed: Float,
    store: SettingsStore,
    voice: VoiceStore,
) {
    SettingsChoiceRow(thisDevice, value = listenVoiceName(listenVoice, state.listenVoices)) {
        store.send(SettingsFeature.Action.PagePushed(SettingsPage.ListenVoicePicker))
    }
    SettingsDivider()
    Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
        Text(stringResource(R.string.settings_voice_page_speed), style = SettingsText.title, color = OpenCodeTheme.colors.text)
        val number = remember { NumberFormat.getNumberInstance() }
        SettingsSegmentedControl(
            ListenPlace.speeds, listenSpeed, { "${number.format(it)}×" },
            { voice.send(VoiceSettingsFeature.Action.ListenSpeedPicked(it)) },
        )
    }
}

private class VoicePageWords(
    val talk: String,
    val aloud: String,
    val key: String,
    val keyFooter: String,
    val calls: String,
    val whoReads: String,
    val thisDevice: String,
)

private fun pickEngine(engine: VoiceEngine, voice: VoiceStore, settings: (HomeSettingsFeature.Action) -> Unit) {
    voice.send(VoiceSettingsFeature.Action.TalkWaySelected(TalkWay.ownKey))
    voice.send(VoiceSettingsFeature.Action.VoiceEngineChanged(engine))
    settings(HomeSettingsFeature.Action.VoiceEngineChanged(engine))
}

/** The four signs in the order a talk goes. Large text sets them two by two. */
@Composable
private fun VoiceParts(picked: VoicePart, onPick: (VoicePart) -> Unit, value: @Composable (VoicePart) -> String) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp).selectableGroup(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        for (row in VoicePart.entries.chunked(if (isAccessibilitySize()) 2 else 4)) {
            Row(Modifier.fillMaxWidth().height(IntrinsicSize.Max), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (part in row) VoicePartTab(part, value(part), part == picked, Modifier.weight(1f).fillMaxHeight()) { onPick(part) }
            }
        }
    }
}

@Composable
private fun VoicePartTab(part: VoicePart, value: String, isPicked: Boolean, modifier: Modifier, onPick: () -> Unit) {
    val colors = OpenCodeTheme.colors
    val spec = MotionRole.MicroOut.animation<androidx.compose.ui.graphics.Color>(reduceMotion = rememberReduceMotion())
    val fill by animateColorAsState(if (isPicked) colors.accent.copy(alpha = 0.12f) else colors.groupedCard, spec, label = "voice.part.fill")
    val ink by animateColorAsState(if (isPicked) colors.accent else colors.text, spec, label = "voice.part.ink")
    Column(
        modifier.clip(RoundedCornerShape(OpenCodeRadius.card)).background(fill)
            .selectable(isPicked, role = Role.Tab, onClick = onPick)
            .semantics(mergeDescendants = true) {}
            .padding(horizontal = 4.dp, vertical = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(painterResource(part.sign), contentDescription = null, tint = ink, modifier = Modifier.size(36.dp))
        Text(
            stringResource(part.title), style = OpenCodeTextStyles.footnote.copy(fontWeight = FontWeight.SemiBold), color = colors.text,
            textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis,
        )
        Text(value, style = OpenCodeTextStyles.caption1, color = colors.secondaryText, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/** One of a list to pick from; [onPick] null when there is nothing else to pick. */
@Composable
internal fun ChoiceRow(title: String, note: String?, isPicked: Boolean, onPick: (() -> Unit)? = null) {
    SettingsRowFrame(Modifier.semantics(mergeDescendants = true) { selected = isPicked }, onClick = onPick, role = Role.RadioButton) {
        SettingsRowText(title, note, Modifier.weight(1f), summaryLines = 3)
        Box(Modifier.size(20.dp)) {
            if (isPicked) OpenCodeIcon(SFSymbol.Checkmark, contentDescription = null, size = 20.dp, tint = OpenCodeTheme.colors.selection)
        }
    }
}

/** Who runs the talk, and which of its models. */
@Composable
private fun ColumnScope.ThinksRows(
    state: VoiceSettingsFeature.State, engine: VoiceEngine?, store: SettingsStore, voice: VoiceStore, settings: (HomeSettingsFeature.Action) -> Unit,
) {
    if (state.offersFreeTalk) {
        ChoiceRow(
            stringResource(R.string.settings_voice_page_free_title, ThisDevice.name),
            stringResource(R.string.settings_voice_page_free_note),
            isPicked = state.talksFree,
        ) { voice.send(VoiceSettingsFeature.Action.TalkWaySelected(TalkWay.free)) }
        if (state.talksFree) CallWaitsNote(store, CallSetting.Talk)
        SettingsDivider()
    }
    if (state.showsProviderRow) {
        VoiceProviderSettingsRow(state) { store.send(SettingsFeature.Action.PagePushed(SettingsPage.VoiceProvider())) }
        CallWaitsNote(store, CallSetting.Provider)
    }
    if (engine != null) {
        // RHOBEAR's own shows only while the connected server's catalog offers it.
        val providers = VoiceProvider.allCases + if (state.rhoOmniAvailable) listOf(VoiceProvider.rhobear) else emptyList()
        providers.flatMap { it.engines }.forEachIndexed { index, option ->
            if (index > 0 || state.showsProviderRow) SettingsDivider()
            val note = if (option == VoiceEngine.grok) stringResource(R.string.settings_voice_page_own_key_note, option.provider.displayName) else option.provider.displayName
            val isPicked = option == engine && !state.talksFree
            ChoiceRow(option.title, note, isPicked) { pickEngine(option, voice, settings) }
            if (isPicked) CallWaitsNote(store, CallSetting.Talk)
        }
    }
    val server = state.connectedServer?.persistenceID
    if (engine == VoiceEngine.rhobearOmni && server != null && state.availableRhoModels.size > 1) {
        val serverDefault = stringResource(R.string.settings_sessions_server_default)
        SettingsDivider()
        SettingsMenuRow<String?>(
            title = stringResource(R.string.settings_voice_model),
            // A saved choice the catalog hasn't answered for yet still goes with every request: show it.
            value = state.selectedRhoModel?.let { it.name ?: it.id } ?: state.rhoVoiceSelection.modelID ?: serverDefault,
            selection = state.selectedRhoModel?.id,
            options = listOf(SettingsMenuOption<String?>(null, serverDefault)) + state.availableRhoModels.map { SettingsMenuOption<String?>(it.id, it.name ?: it.id) },
            onSelect = { voice.send(VoiceSettingsFeature.Action.RhoVoiceModelSelected(server, it)) },
        )
        CallWaitsNote(store, CallSetting.Model)
    }
    if (state.showsDelegatorRow) {
        SettingsDivider()
        VoiceDelegatorSettingsRow(state) { store.send(SettingsFeature.Action.PagePushed(SettingsPage.VoiceDelegator)) }
        CallWaitsNote(store, CallSetting.Delegator)
    }
}

@Composable
private fun TalkVoiceRows(state: VoiceSettingsFeature.State, engine: VoiceEngine?, callVoice: String, store: SettingsStore, voice: VoiceStore) {
    val title = stringResource(R.string.settings_voice_call_voice)
    val server = state.connectedServer?.persistenceID
    if (engine != VoiceEngine.rhobearOmni || server == null) {
        SettingsChoiceRow(title, value = callVoice) { store.send(SettingsFeature.Action.PagePushed(SettingsPage.CallVoicePicker)) }
        return
    }
    val serverDefault = stringResource(R.string.settings_sessions_server_default)
    SettingsMenuRow<String?>(
        title = title,
        value = state.selectedRhoVoice?.let { it.name ?: it.id } ?: state.rhoVoiceSelection.voiceID ?: serverDefault,
        selection = state.selectedRhoVoice?.id,
        options = listOf(SettingsMenuOption<String?>(null, serverDefault)) + state.availableRhoVoices.map { SettingsMenuOption<String?>(it.id, it.name ?: it.id) },
        onSelect = { voice.send(VoiceSettingsFeature.Action.RhoVoiceSelected(server, it)) },
    )
}

@Composable
private fun TurnsRows(turns: VoiceTurns, onChange: (VoiceTurns) -> Unit) {
    val isSimple = turns.mode == VoiceTurns.Mode.simple
    Column(Modifier.selectableGroup()) {
        ChoiceRow(stringResource(R.string.settings_voice_page_smart), stringResource(R.string.settings_voice_page_smart_note), !isSimple) {
            onChange(turns.copy(mode = VoiceTurns.Mode.smart))
        }
        SettingsDivider()
        ChoiceRow(stringResource(R.string.settings_voice_page_simple), stringResource(R.string.settings_voice_page_simple_note), isSimple) {
            onChange(turns.copy(mode = VoiceTurns.Mode.simple))
        }
    }
    SettingsDivider()
    if (!isSimple) {
        SettingsFooterText(stringResource(R.string.settings_voice_page_smart_how), Modifier.padding(16.dp))
        return
    }
    val seconds = remember { NumberFormat.getNumberInstance().apply { minimumFractionDigits = 1; maximumFractionDigits = 1 } }
    val percent = remember { NumberFormat.getPercentInstance() }
    TurnSlider(
        stringResource(R.string.settings_voice_page_pause), stringResource(R.string.settings_voice_page_pause_value, seconds.format(turns.pause / 1000.0)), null,
        stringResource(R.string.settings_voice_page_pause_low), stringResource(R.string.settings_voice_page_pause_high), turns.pause, VoiceTurns.PAUSE, 100,
    ) { onChange(turns.copy(pause = it)) }
    TurnSlider(
        stringResource(R.string.settings_voice_page_loudness), percent.format(turns.loudness / 100.0), stringResource(R.string.settings_voice_page_loudness_note),
        stringResource(R.string.settings_voice_page_loudness_low), stringResource(R.string.settings_voice_page_loudness_high), turns.loudness, VoiceTurns.LOUDNESS, 5,
    ) { onChange(turns.copy(loudness = it)) }
    if (!turns.isNormal) {
        SettingsDivider()
        SettingsButtonRow(stringResource(R.string.settings_voice_page_normal), onClick = { onChange(VoiceTurns(mode = turns.mode)) })
    }
}

@Composable
private fun TurnSlider(
    title: String, value: String, note: String?, low: String, high: String, at: Int, range: IntRange, step: Int, onChange: (Int) -> Unit,
) {
    val colors = OpenCodeTheme.colors
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(title, style = SettingsText.title, color = colors.text, modifier = Modifier.weight(1f))
            Text(value, style = SettingsText.title, color = colors.secondaryText)
        }
        Slider(
            value = at.toFloat(),
            onValueChange = { onChange(((it - range.first) / step).roundToInt() * step + range.first) },
            valueRange = range.first.toFloat()..range.last.toFloat(),
            colors = SliderDefaults.colors(thumbColor = colors.selection, activeTrackColor = colors.selection, inactiveTrackColor = colors.selection.copy(alpha = 0.18f)),
            modifier = Modifier.semantics {
                contentDescription = title
                stateDescription = value
            },
        )
        Row {
            Text(low, style = SettingsText.summary, color = colors.secondaryText, modifier = Modifier.weight(1f))
            Text(high, style = SettingsText.summary, color = colors.secondaryText)
        }
        note?.let { SettingsFooterText(it, Modifier.padding(top = 4.dp)) }
    }
}

/** One field for every key. While a computer runs the talks, the way to one's own key. */
@Composable
private fun KeyRows(state: VoiceSettingsFeature.State, store: SettingsStore, voice: VoiceStore) {
    val reduceMotion = rememberReduceMotion()
    if (!state.keySource.isPhoneKey) {
        SettingsRow(stringResource(R.string.settings_voice_account_title), symbol = null) { store.send(SettingsFeature.Action.PagePushed(SettingsPage.VoiceAccount)) }
        return
    }
    KeyRow(state, reduceMotion) { voice.send(VoiceSettingsFeature.Action.KeyRowTapped) }
    AnimatedVisibility(visible = state.isEditingKey, enter = keyEditorEnter(reduceMotion), exit = keyEditorExit(reduceMotion)) {
        Column {
            SettingsDivider()
            VoiceKeyEditor(state, voice)
        }
    }
}

@Composable
private fun CallRows(state: VoiceSettingsFeature.State, store: SettingsStore, voice: VoiceStore, settings: (HomeSettingsFeature.Action) -> Unit) {
    val showsRaiseToTalk = remember { ai.opencode.core.dependencies.dependency(ai.opencode.feature.voice.RaiseToEarClient).isSupported() }
    SettingsToggleRow(
        stringResource(R.string.settings_voice_enable),
        checked = state.voiceModeEnabled,
        onCheckedChange = {
            voice.send(VoiceSettingsFeature.Action.VoiceModeEnabledChanged(it))
            settings(HomeSettingsFeature.Action.VoiceModeEnabledChanged(it))
        },
    )
    SettingsDivider()
    if (state.voiceModeEnabled && showsRaiseToTalk) {
        val raise = { on: Boolean ->
            voice.send(VoiceSettingsFeature.Action.RaiseToTalkChanged(on))
            settings(HomeSettingsFeature.Action.RaiseToTalkChanged(on))
        }
        val hint = stringResource(R.string.settings_voice_raise_to_talk_hint)
        SettingsToggleRow(
            stringResource(R.string.settings_voice_raise_to_talk),
            checked = state.raiseToTalk,
            onCheckedChange = raise,
            // TalkBack's click label (“Double tap to …”).
            modifier = Modifier.semantics { onClick(label = hint) { raise(!state.raiseToTalk); true } },
        )
        SettingsDivider()
    }
    if (state.voiceModeEnabled) {
        SettingsMenuRow(
            title = stringResource(R.string.settings_voice_call_sounds),
            value = state.callSoundPack.title,
            selection = state.callSoundPack,
            sections = listOf(null to VoiceCallSoundPack.entries.map { SettingsMenuOption(it, it.title) }),
            onSelect = { voice.send(VoiceSettingsFeature.Action.CallSoundPackSelected(it)) },
        )
        SettingsDivider()
    }
    SettingsRow(stringResource(R.string.settings_voice_call_history), symbol = null) { store.send(SettingsFeature.Action.PagePushed(SettingsPage.CallHistory)) }
}
