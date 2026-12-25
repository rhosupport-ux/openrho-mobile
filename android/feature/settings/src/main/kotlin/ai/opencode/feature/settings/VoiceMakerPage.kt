package ai.opencode.feature.settings

import ai.opencode.core.ui.LoadingRows
import ai.opencode.core.ui.OpenCodeErrorText
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeShape
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.ThisDevice
import ai.opencode.core.ui.openCodeTapTarget
import ai.opencode.feature.voice.VoiceMaker
import ai.opencode.feature.voice.VoiceMakerModelsAnswer
import ai.opencode.feature.voice.VoiceMakerPart
import ai.opencode.feature.voice.VoiceMakerPick
import ai.opencode.feature.voice.VoiceMakerSample
import ai.opencode.feature.voice.VoiceMakerVoice
import ai.opencode.feature.voice.VoiceMakerVoicesAnswer
import ai.opencode.feature.voice.VoiceMakerWire
import ai.opencode.feature.voice.VoiceSpeechModel
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp

/**
 * Settings › Voice › Hears or Speaks: free on this phone, then the makers the computer lists with a
 * key, and Add Another closed under them.
 */
@Composable
internal fun ColumnScope.VoiceMakerList(
    part: VoiceMakerPart,
    state: VoiceSettingsFeature.State,
    voice: VoiceStore,
    onOpenModels: (VoiceMakerPart, String) -> Unit,
    onOpenKeys: () -> Unit,
) {
    val pick = state.makerPick(part)
    val makers = state.makersAnswer
    val thisDevice = stringResource(if (ThisDevice.isTablet) R.string.settings_voice_page_own_tablet else R.string.settings_voice_page_own_phone)
    val freeNote = when (part) {
        VoiceMakerPart.Hears -> stringResource(R.string.settings_voice_page_maker_free_hears_note, ThisDevice.name)
        VoiceMakerPart.Speaks -> stringResource(R.string.settings_voice_page_maker_free_speaks_note, ThisDevice.name)
    }
    ChoiceRow(thisDevice, freeNote, isPicked = pick == null) {
        voice.send(VoiceSettingsFeature.Action.MakerChoiceCleared(part))
    }
    makers.ready(part).forEach { maker ->
        SettingsDivider()
        val isPicked = pick?.maker == maker.id
        val summary = when {
            isPicked -> pick?.title ?: maker.name
            maker.ownAddress -> stringResource(R.string.settings_voice_page_maker_own_address)
            else -> stringResource(R.string.settings_voice_page_maker_on_computer)
        }
        MakerRow(maker.name, summary, isPicked) { onOpenModels(part, maker.id) }
    }
    val needing = makers.needingAKey(part)
    if (needing.isNotEmpty()) {
        SettingsDivider()
        var isOpen by rememberSaveable(part) { mutableStateOf(false) }
        val openLabel = stringResource(R.string.settings_voice_page_maker_add_another)
        val stateLabel = stringResource(
            if (isOpen) R.string.settings_voice_page_maker_expanded else R.string.settings_voice_page_maker_collapsed,
        )
        SettingsRowFrame(
            Modifier.semantics(mergeDescendants = true) {
                contentDescription = openLabel
                stateDescription = stateLabel
            },
            onClick = { isOpen = !isOpen },
        ) {
            Text(openLabel, style = SettingsText.title, color = OpenCodeTheme.colors.text, modifier = Modifier.weight(1f))
            OpenCodeIcon(SFSymbol.ChevronDown, contentDescription = null, size = 16.dp, tint = OpenCodeTheme.colors.secondaryText)
        }
        if (isOpen) {
            needing.forEach { maker ->
                SettingsDivider()
                MakerRow(
                    maker.name,
                    maker.problem?.sentence ?: stringResource(R.string.settings_voice_page_maker_needs_key),
                    isPicked = false,
                    onClick = onOpenKeys,
                )
                val address = maker.keyUrl
                if (address != null) {
                    SettingsDivider()
                    SettingsButtonRow(
                        stringResource(R.string.settings_voice_page_maker_make_key, maker.name),
                        onClick = { voice.send(VoiceSettingsFeature.Action.MakerKeyPageOpened(address)) },
                    )
                }
            }
        }
    }
}

/** A maker's name and what it is doing now; a tap opens its models. */
@Composable
private fun MakerRow(title: String, summary: String, isPicked: Boolean, onClick: () -> Unit) {
    SettingsRowFrame(Modifier.semantics(mergeDescendants = true) { selected = isPicked }, onClick = onClick) {
        SettingsRowText(title, summary, Modifier.weight(1f))
        Box(Modifier.size(20.dp)) {
            if (isPicked) OpenCodeIcon(SFSymbol.Checkmark, contentDescription = null, size = 20.dp, tint = OpenCodeTheme.colors.selection)
        }
    }
}

/** Settings › Voice › a maker: what it offers, live from its own list. */
@Composable
internal fun VoiceMakerModelsPage(store: SettingsStore, part: VoiceMakerPart, makerID: String) {
    val voice = rememberVoiceStore(store)
    val state = rememberVoiceState(voice)
    val maker = state.makersAnswer.makers.firstOrNull { it.id == makerID }
    val name = maker?.name ?: "RHOBEAR Voices".takeIf { makerID == "rhobear" } ?: state.makerPick(part)?.takeIf { it.maker == makerID }?.makerName ?: makerID
    LaunchedEffect(makerID) { voice.send(VoiceSettingsFeature.Action.MakerModelsAsked(makerID)) }
    val asking = stringResource(R.string.settings_voice_page_maker_asking, name)
    val footer = stringResource(
        if (part == VoiceMakerPart.Speaks) R.string.settings_voice_page_maker_speaks_footer else R.string.settings_voice_page_maker_hears_footer,
        name,
    )
    SettingsPageScaffold(title = name, store = store) {
        settingsSection(key = "models", footer = footerText(footer)) {
            when (val answer = state.makerModels[makerID]) {
                null -> AskingRow(asking)
                VoiceMakerModelsAnswer.NoAnswer -> {
                    Text(stringResource(R.string.settings_voice_page_maker_didnt_answer, name), style = SettingsText.title, color = OpenCodeTheme.colors.text)
                    SettingsButtonRow(
                        stringResource(R.string.settings_voice_page_maker_try_again),
                        onClick = { voice.send(VoiceSettingsFeature.Action.MakerModelsAsked(makerID)) },
                    )
                }
                VoiceMakerModelsAnswer.NoRoute ->
                    Text(stringResource(R.string.settings_voice_page_maker_needs_update, name), style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
                is VoiceMakerModelsAnswer.Listed -> when (part) {
                    VoiceMakerPart.Speaks -> if (answer.models.speech.isEmpty()) {
                        TypedModelRows(part, makerID, name, state, voice) { modelID ->
                            store.send(SettingsFeature.Action.PagePushed(SettingsPage.VoiceMakerVoices(makerID, modelID)))
                        }
                    } else {
                        answer.models.speech.forEachIndexed { index, model ->
                            if (index > 0) SettingsDivider()
                            ModelRow(model.name, modelNote(model, name)) {
                                store.send(SettingsFeature.Action.PagePushed(SettingsPage.VoiceMakerVoices(makerID, model.id)))
                            }
                        }
                    }
                    VoiceMakerPart.Hears -> if (answer.models.transcription.isEmpty()) {
                        TypedModelRows(part, makerID, name, state, voice) { }
                    } else {
                        answer.models.transcription.forEachIndexed { index, model ->
                            if (index > 0) SettingsDivider()
                            val picked = state.makerPick(VoiceMakerPart.Hears)
                            ChoiceRow(
                                model.name,
                                model.price?.text(name),
                                isPicked = picked != null && picked.maker == makerID && picked.model == model.id,
                            ) {
                                voice.send(
                                    VoiceSettingsFeature.Action.MakerChoiceMade(
                                        VoiceMakerPart.Hears,
                                        VoiceMakerPick(maker = makerID, makerName = name, model = model.id, modelName = model.name),
                                    ),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** What a model costs under its name: how many voices it has, then its price. */
private fun modelNote(model: VoiceSpeechModel, maker: String): String? =
    listOfNotNull(model.voicesNote, model.price?.text(maker)).joinToString(" · ").ifEmpty { null }

@Composable
private fun AskingRow(text: String) {
    LoadingRows(text, Modifier.padding(horizontal = 16.dp, vertical = 16.dp), count = 4)
}

/** A model's name and what it costs; a tap opens its voices. */
@Composable
private fun ModelRow(title: String, note: String?, onClick: () -> Unit) {
    SettingsRowFrame(onClick = onClick) {
        SettingsRowText(title, note, Modifier.weight(1f), summaryLines = 3)
    }
}

/** It names none itself, as one's own address may: the person does. */
@Composable
private fun ColumnScope.TypedModelRows(
    part: VoiceMakerPart,
    makerID: String,
    name: String,
    state: VoiceSettingsFeature.State,
    voice: VoiceStore,
    onOpenVoices: (String) -> Unit,
) {
    val picked = state.makerPick(part)?.takeIf { it.maker == makerID }
    SettingsRowFrame {
        SettingsRowText(stringResource(R.string.settings_voice_page_maker_names_no_models, name), null, Modifier.weight(1f), summaryLines = 4)
    }
    SettingsDivider()
    TypedNameRow(title = stringResource(R.string.settings_voice_page_maker_model), name = picked?.model.orEmpty()) { typed ->
        voice.send(
            VoiceSettingsFeature.Action.MakerChoiceMade(
                part,
                VoiceMakerPick(
                    maker = makerID, makerName = name, model = typed, modelName = typed,
                    voice = picked?.voice, voiceName = picked?.voiceName,
                ),
            ),
        )
        if (part == VoiceMakerPart.Speaks) onOpenVoices(typed)
    }
    if (part == VoiceMakerPart.Speaks && picked != null) {
        SettingsDivider()
        SettingsRow(stringResource(R.string.settings_voice_page_maker_voice), symbol = null, value = picked.voiceName ?: picked.modelName) {
            onOpenVoices(picked.model)
        }
    }
}

/** A name typed where the maker lists none. */
@Composable
private fun TypedNameRow(title: String, name: String, onUse: (String) -> Unit) {
    var text by rememberSaveable(title) { mutableStateOf(name) }
    val trimmed = text.trim()
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        OpenCodeTextField(
            value = text,
            onValueChange = { text = it },
            placeholder = title,
            singleLine = true,
            modifier = Modifier.weight(1f),
        )
        FilledTonalButton(onClick = { if (trimmed.isNotEmpty()) onUse(trimmed) }, enabled = trimmed.isNotEmpty(), shape = OpenCodeShape.control) {
            Text(stringResource(R.string.settings_voice_page_maker_use))
        }
    }
}

/** Settings › Voice › a model's voices: a tap picks one, its play button speaks one short sentence through the computer. */
@Composable
internal fun VoiceMakerVoicesPage(store: SettingsStore, makerID: String, modelID: String) {
    val voice = rememberVoiceStore(store)
    val state = rememberVoiceState(voice)
    val maker = state.makersAnswer.makers.firstOrNull { it.id == makerID }
    val name = maker?.name ?: "RHOBEAR Voices".takeIf { makerID == "rhobear" } ?: state.makerPick(VoiceMakerPart.Speaks)?.takeIf { it.maker == makerID }?.makerName ?: makerID
    val picked = state.makerPick(VoiceMakerPart.Speaks)?.takeIf { it.maker == makerID && it.model == modelID }
    val model = state.makerModels[makerID]?.models?.speech?.firstOrNull { it.id == modelID }
        ?: VoiceSpeechModel(modelID, picked?.modelName ?: modelID)
    var search by rememberSaveable(makerID, modelID) { mutableStateOf("") }
    LaunchedEffect(makerID, modelID) { voice.send(VoiceSettingsFeature.Action.MakerVoicesAsked(makerID, modelID)) }
    DisposableEffect(voice) { onDispose { voice.send(VoiceSettingsFeature.Action.MakerSampleStopped) } }
    val answer = state.makerVoices[VoiceMakerSample.key(makerID, modelID, "")]
    val voices = answer?.voices.orEmpty()
    val needle = search.trim()
    val shown = if (needle.isEmpty()) {
        voices
    } else {
        voices.filter {
            it.name.contains(needle, ignoreCase = true) || it.about.orEmpty().contains(needle, ignoreCase = true) ||
                it.language.orEmpty().contains(needle, ignoreCase = true)
        }
    }
    val asking = stringResource(R.string.settings_voice_page_maker_asking, name)
    val paidFooter = stringResource(R.string.settings_voice_page_maker_paid_play_footer, VoiceMakerWire.sampleCharacters, name)
    val playing = state.previewingMakerVoice
    val pickVoice: (VoiceMakerVoice?) -> Unit = { entry ->
        voice.send(
            VoiceSettingsFeature.Action.MakerChoiceMade(
                VoiceMakerPart.Speaks,
                VoiceMakerPick(
                    maker = makerID, makerName = name, model = model.id, modelName = model.name,
                    voice = entry?.id, voiceName = entry?.name,
                ),
            ),
        )
    }
    val sampled = maker ?: VoiceMaker(id = makerID, name = name, ready = true, speaks = true, hears = false)
    SettingsPageScaffold(title = stringResource(R.string.settings_voice_page_maker_voice), store = store) {
        state.makerSampleError?.let { error ->
            settingsSection(key = "error") {
                SettingsRowFrame {
                    OpenCodeIcon(SFSymbol.ExclamationmarkCircleFill, contentDescription = null, size = 18.dp, tint = OpenCodeTheme.colors.danger)
                    OpenCodeErrorText(error, style = OpenCodeTextStyles.subheadline)
                }
            }
        }
        settingsSection(
            key = "voices",
            footer = if (voices.any { it.sample == null }) footerText(paidFooter) else null,
        ) {
            ChoiceRow(
                stringResource(R.string.settings_voice_page_maker_whatever_it_picks),
                stringResource(R.string.settings_voice_page_maker_whatever_note),
                isPicked = picked != null && picked.voice == null,
            ) { pickVoice(null) }
            when (answer) {
                null -> {
                    SettingsDivider()
                    AskingRow(asking)
                }
                VoiceMakerVoicesAnswer.NoAnswer -> {
                    SettingsDivider()
                    Text(stringResource(R.string.settings_voice_page_maker_didnt_answer, name), style = SettingsText.title, color = OpenCodeTheme.colors.text)
                    SettingsButtonRow(
                        stringResource(R.string.settings_voice_page_maker_try_again),
                        onClick = { voice.send(VoiceSettingsFeature.Action.MakerVoicesAsked(makerID, modelID)) },
                    )
                }
                is VoiceMakerVoicesAnswer.Listed -> {
                    if (answer.voices.isEmpty()) {
                        SettingsDivider()
                        TypedNameRow(
                            title = stringResource(R.string.settings_voice_page_maker_voice_name),
                            name = picked?.voice.orEmpty(),
                        ) { typed -> pickVoice(VoiceMakerVoice(typed, typed)) }
                    } else {
                        SettingsDivider()
                        OpenCodeTextField(
                            value = search,
                            onValueChange = { search = it },
                            placeholder = stringResource(R.string.settings_voice_page_maker_search_voices),
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                        )
                        shown.forEach { entry ->
                            SettingsDivider()
                            VoiceRow(
                                voice = entry,
                                maker = name,
                                face = voiceFace(makerID, entry.id),
                                isPicked = picked?.voice == entry.id,
                                isPlaying = playing == VoiceMakerSample.key(makerID, modelID, entry.id),
                                onPick = { pickVoice(entry) },
                                onPlay = { voice.send(VoiceSettingsFeature.Action.MakerSampleTapped(sampled, modelID, entry)) },
                            )
                        }
                    }
                }
            }
        }
    }
}

/** One drawn character for each voice of ours. Another maker's voice with the same name is somebody else. */
internal fun voiceFace(makerID: String, voiceID: String): Int? =
    if (makerID != "rhobear") {
        null
    } else {
        when (voiceID) {
            "alba" -> R.drawable.voice_face_alba
            "michael" -> R.drawable.voice_face_michael
            "fantine" -> R.drawable.voice_face_fantine
            "june" -> R.drawable.voice_face_june
            "rowan" -> R.drawable.voice_face_rowan
            "wren" -> R.drawable.voice_face_wren
            "cal" -> R.drawable.voice_face_cal
            "otis" -> R.drawable.voice_face_otis
            "rhett" -> R.drawable.voice_face_rhett
            else -> null
        }
    }

@Composable
private fun VoiceRow(
    voice: VoiceMakerVoice,
    maker: String,
    face: Int?,
    isPicked: Boolean,
    isPlaying: Boolean,
    onPick: () -> Unit,
    onPlay: () -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        SettingsRowFrame(
            Modifier.weight(1f).semantics(mergeDescendants = true) { selected = isPicked },
            onClick = onPick,
            role = Role.RadioButton,
        ) {
            face?.let {
                Image(painterResource(it), contentDescription = null, modifier = Modifier.padding(end = 10.dp).size(28.dp).clip(CircleShape))
            }
            SettingsRowText(voice.name, voice.detail, Modifier.weight(1f))
            Box(Modifier.size(20.dp)) {
                if (isPicked) OpenCodeIcon(SFSymbol.Checkmark, contentDescription = null, size = 20.dp, tint = OpenCodeTheme.colors.selection)
            }
        }
        val playLabel = stringResource(if (isPlaying) R.string.settings_voice_page_maker_stop else R.string.settings_voice_page_maker_play, voice.name)
        val playState = when {
            isPlaying -> stringResource(R.string.settings_voice_page_maker_playing)
            voice.sample == null -> stringResource(R.string.settings_voice_page_maker_play_hint, maker)
            else -> ""
        }
        Box(
            Modifier
                .padding(end = 8.dp)
                .clickable(role = Role.Button, onClick = onPlay)
                .openCodeTapTarget()
                .semantics {
                    contentDescription = playLabel
                    stateDescription = playState
                },
            contentAlignment = Alignment.Center,
        ) {
            Box(
                Modifier
                    .size(28.dp)
                    .clip(CircleShape)
                    .background(if (isPlaying) OpenCodeTheme.colors.selection.copy(alpha = 0.15f) else OpenCodeTheme.colors.text.copy(alpha = 0.06f)),
                contentAlignment = Alignment.Center,
            ) {
                OpenCodeIcon(
                    if (isPlaying) SFSymbol.StopFill else SFSymbol.PlayFill,
                    contentDescription = null,
                    size = 14.dp,
                    tint = if (isPlaying) OpenCodeTheme.colors.selection else OpenCodeTheme.colors.secondaryText,
                )
            }
        }
    }
}
