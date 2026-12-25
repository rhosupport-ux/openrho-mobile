package ai.opencode.feature.settings.phonemodels

import ai.opencode.core.R as CoreR
import ai.opencode.core.diagnostics.HidesFromScreenshots
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Store
import ai.opencode.core.store.observe
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeSheetHandle
import ai.opencode.core.ui.OpenCodeShape
import ai.opencode.core.ui.OpenCodeTextField
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.core.ui.ThisDevice
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.SettingsDivider
import ai.opencode.feature.settings.SettingsFeature
import ai.opencode.feature.settings.SettingsFooterText
import ai.opencode.feature.settings.SettingsPageScaffold
import ai.opencode.feature.settings.SettingsRowFrame
import ai.opencode.feature.settings.SettingsSection
import ai.opencode.feature.settings.SettingsStore
import ai.opencode.feature.settings.SettingsText
import ai.opencode.feature.settings.footerText
import ai.opencode.feature.settings.phonemodels.PhoneModelsFeature.Action
import ai.opencode.feature.settings.phonemodels.PhoneModelsFeature.State
import ai.opencode.feature.settings.serverdetails.TrayHeader
import ai.opencode.feature.settings.settingsSection
import ai.opencode.feature.voice.PhoneVoice
import ai.opencode.feature.voice.VoiceSharedKeys
import ai.opencode.phone.PhoneModelCard
import ai.opencode.phone.PhoneModelFailure
import ai.opencode.phone.PhoneModelHit
import ai.opencode.phone.PhoneModelState
import ai.opencode.phone.PhoneModelVerdict
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlinx.coroutines.launch

/** Settings › Models on this phone (iOS `PhoneModelsView`). */
@Composable
fun PhoneModelsView(settings: SettingsStore) = PhoneModelsPage(onBack = { settings.send(SettingsFeature.Action.BackTapped) })

/** The same page before there is a computer, in place of the start's tabs: with a model ready, [onChat] opens the first chat with it. */
@Composable
fun FirstPhoneModelsView(onClose: () -> Unit, onChat: () -> Unit) {
    BackHandler(onBack = onClose)
    PhoneModelsPage(onClose, onChat)
}

/** Its store lives as long as the page. */
@Composable
private fun PhoneModelsPage(onBack: () -> Unit, onChat: (() -> Unit)? = null) {
    val store = remember { Store(State(), PhoneModelsFeature()) }
    val state by store.observe { it }
    LaunchedEffect(store) { store.send(Action.Task) }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { store.send(Action.LinkAsked) }
    DisposableEffect(store) {
        onDispose {
            store.send(Action.Disappeared)
            store.close()
        }
    }

    SettingsPageScaffold(
        title = stringResource(R.string.settings_phone_models_title, ThisDevice.name),
        onBack = onBack,
        bottomBar = {
            if (onChat != null && state.onPhone.any { state.stateOf(it.id) == PhoneModelState.Ready }) {
                OpenCodePrimaryButton(
                    stringResource(R.string.settings_phone_models_chat),
                    onClick = onChat,
                    modifier = Modifier.fillMaxWidth().background(OpenCodeTheme.colors.groupedCanvas).navigationBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp),
                )
            }
        },
    ) {
        phoneModels(state, store::send)
    }
    Questions(state, store::send)
    state.detailsFor?.let { FilesSheet(state, it, store::send) }
}

private fun LazyListScope.phoneModels(state: State, send: (Action) -> Unit) {
    item(key = "intro") {
        SettingsFooterText(
            stringResource(if (state.canRun) R.string.settings_phone_models_intro else R.string.settings_phone_models_cannot_run, ThisDevice.name),
            Modifier.padding(horizontal = 32.dp, vertical = 8.dp),
        )
    }
    if (state.isReading) {
        settingsSection(key = "reading") { Busy(stringResource(R.string.settings_phone_models_reading, ThisDevice.name)) }
        return
    }
    if (state.link == PhoneLink.Offline) {
        settingsSection(key = "offline") {
            Lines {
                Text(stringResource(R.string.settings_phone_models_no_internet), style = SettingsText.title, color = OpenCodeTheme.colors.text)
                Small(stringResource(R.string.settings_phone_models_no_internet_more))
            }
        }
    }
    state.note?.let { note ->
        settingsSection(key = "note") {
            SettingsRowFrame {
                OpenCodeIcon(SFSymbol.CheckmarkCircleFill, contentDescription = null, size = 20.dp, tint = OpenCodeTheme.colors.done)
                Text(
                    note,
                    style = SettingsText.title,
                    color = OpenCodeTheme.colors.text,
                    modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite },
                )
                TextButton(onClick = { send(Action.NoteDismissed) }) { Text(stringResource(CoreR.string.common_done)) }
            }
        }
    }
    if (state.canRun || state.onPhone.isNotEmpty()) onPhone(state, send)
    if (!state.canRun) {
        voices(state, send)
        return
    }
    offered(state, PhoneModelVerdict.Well, send)
    offered(state, PhoneModelVerdict.Slowly, send)
    voices(state, send)
    tooBig(state.offered(PhoneModelVerdict.No))
    search(state, send)
    if (state.showsKeyField) {
        item(key = "key") {
            SettingsSection(
                header = stringResource(R.string.settings_phone_models_key_title),
                footer = footerText(stringResource(R.string.settings_phone_models_key_more, ThisDevice.name)),
            ) { Lines { KeyField(state, send) } }
        }
    }
}

private fun LazyListScope.onPhone(state: State, send: (Action) -> Unit) {
    item(key = "on-phone") {
        SettingsSection(
            header = stringResource(R.string.settings_phone_models_on_phone, ThisDevice.name),
            footer = footerText(spaceLine(state)),
        ) {
            val offers = state.onPhone
            if (offers.isEmpty()) {
                val fits = state.offered(PhoneModelVerdict.Well).isNotEmpty()
                Lines {
                    Small(stringResource(if (fits) R.string.settings_phone_models_empty_offered else R.string.settings_phone_models_empty, ThisDevice.name))
                }
            }
            offers.forEachIndexed { index, offer ->
                if (index > 0) SettingsDivider()
                ModelRow(state, offer, send)
            }
        }
    }
}

private fun LazyListScope.offered(state: State, verdict: PhoneModelVerdict, send: (Action) -> Unit) {
    val offers = state.offered(verdict)
    if (offers.isEmpty()) return
    item(key = "offered-$verdict") {
        SettingsSection(
            header = verdict.title,
            footer = if (verdict == PhoneModelVerdict.Slowly) footerText(stringResource(R.string.settings_phone_models_runs_slowly_more)) else null,
        ) {
            offers.forEachIndexed { index, offer ->
                if (index > 0) SettingsDivider()
                ModelRow(state, offer, send)
            }
        }
    }
}

private fun LazyListScope.voices(state: State, send: (Action) -> Unit) {
    val offers = state.offeredVoices
    if (offers.isEmpty()) return
    item(key = "voices") {
        SettingsSection(header = stringResource(R.string.settings_phone_models_voices)) {
            offers.forEachIndexed { index, offer ->
                if (index > 0) SettingsDivider()
                ModelRow(state, offer, send)
            }
        }
    }
}

/** Folded away: there is nothing to do with them here. */
private fun LazyListScope.tooBig(offers: List<PhoneModelOffer>) {
    if (offers.isEmpty()) return
    item(key = "too-big") {
        var isOpen by rememberSaveable { mutableStateOf(false) }
        val name = PhoneModelVerdict.No.title
        SettingsSection(footer = if (isOpen) footerText(stringResource(R.string.settings_phone_models_too_big_more)) else null) {
            SettingsRowFrame(onClick = { isOpen = !isOpen }) {
                Text(name, style = SettingsText.title, color = OpenCodeTheme.colors.text, modifier = Modifier.weight(1f))
                Text("${offers.size}", style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
                OpenCodeIcon(if (isOpen) SFSymbol.ChevronUp else SFSymbol.ChevronDown, contentDescription = null, size = 16.dp, tint = OpenCodeTheme.colors.secondaryText)
            }
            if (isOpen) {
                offers.forEach { offer ->
                    SettingsDivider()
                    Lines(Modifier.semantics(mergeDescendants = true) {}) {
                        Text(offer.card.name, style = SettingsText.title, color = OpenCodeTheme.colors.text)
                        Small(modelLine(offer.card))
                        Small(offer.purpose)
                    }
                }
            }
        }
    }
}

private fun LazyListScope.search(state: State, send: (Action) -> Unit) {
    item(key = "search") {
        SettingsSection(
            header = stringResource(R.string.settings_phone_models_search),
            footer = footerText(stringResource(R.string.settings_phone_models_search_more)),
        ) {
            Lines {
                OpenCodeTextField(
                    value = state.searchText,
                    onValueChange = { send(Action.SearchTextChanged(it)) },
                    modifier = Modifier.fillMaxWidth(),
                    placeholder = stringResource(R.string.settings_phone_models_search_field),
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { send(Action.SearchSubmitted) }),
                )
                if (state.showsSearchHint) Small(stringResource(R.string.settings_phone_models_search_hint))
                state.searchError?.let { Small(it) }
                if (state.hasSearched && state.searchError == null && state.searchResults.isEmpty()) {
                    Text(stringResource(R.string.settings_phone_models_search_none, state.query), style = SettingsText.title, color = OpenCodeTheme.colors.text)
                    Small(stringResource(R.string.settings_phone_models_search_none_more))
                }
                Buttons {
                    Press(stringResource(CoreR.string.common_search), enabled = state.query.length >= 2 && !state.isSearching) { send(Action.SearchSubmitted) }
                    if (!state.showsKeyField) Press(stringResource(R.string.settings_phone_models_own_key)) { send(Action.KeyFieldShown) }
                }
            }
            if (state.isSearching) Busy(stringResource(R.string.settings_phone_models_searching))
            state.searchResults.forEach { hit ->
                SettingsDivider()
                SettingsRowFrame(onClick = { send(Action.HitTapped(hit)) }) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(hit.title, style = SettingsText.title, color = OpenCodeTheme.colors.text)
                        Small(hit.repo)
                        if (hit.isGated) Small(stringResource(R.string.settings_phone_models_needs_account))
                    }
                }
            }
        }
    }
}

/** One model: its name, maker, size, what it is good for, and the one control its state calls for. */
@Composable
private fun ModelRow(state: State, offer: PhoneModelOffer, send: (Action) -> Unit) {
    val now = state.stateOf(offer.id)
    val waitsFor = state.waitsFor[offer.id]
    val listenVoice = remember { shared(VoiceSharedKeys.listenVoice) }
    val readsWith by listenVoice.flow.collectAsState()
    val isInUse = if (offer.isVoice) readsWith == PhoneVoice.ID else state.inUse == offer.id
    Lines {
        Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, itemVerticalAlignment = Alignment.CenterVertically) {
                Text(offer.card.name, style = SettingsText.title, color = OpenCodeTheme.colors.text)
                badge(now, isInUse)?.let { Small(it) }
            }
            Small(modelLine(offer.card))
            Small(offer.purpose)
        }
        when (now) {
            is PhoneModelState.Loading -> if (waitsFor != null) {
                Small(stringResource(R.string.settings_phone_models_waits_for, waitsFor))
            } else {
                val progress = PhoneBytes.progress(now.done, now.of)
                val label = stringResource(R.string.settings_phone_models_downloading, offer.card.name)
                LinearProgressIndicator(
                    progress = { if (now.of > 0) (now.done.toFloat() / now.of).coerceIn(0f, 1f) else 0f },
                    modifier = Modifier.fillMaxWidth().padding(top = 4.dp).semantics {
                        contentDescription = label
                        stateDescription = progress
                    },
                )
                Small(progress)
            }
            is PhoneModelState.Paused -> Small(stringResource(R.string.settings_phone_models_paused_at, PhoneBytes.progress(now.done, now.of)))
            is PhoneModelState.Failed -> Small(now.failure.pageWords)
            PhoneModelState.Checking -> Busy(stringResource(R.string.settings_phone_models_checking_file), padded = false)
            PhoneModelState.None, PhoneModelState.Ready -> Unit
        }
        if (now != PhoneModelState.Checking) Buttons {
            ModelButtons(now, offer, isInUse, use = { if (offer.isVoice) listenVoice.set(PhoneVoice.ID) else send(Action.UseTapped(offer.id)) }, send)
        }
    }
}

@Composable
private fun ModelButtons(now: PhoneModelState, offer: PhoneModelOffer, isInUse: Boolean, use: () -> Unit, send: (Action) -> Unit) {
    val name = offer.card.name
    when (now) {
        PhoneModelState.None -> Press(stringResource(R.string.settings_phone_models_download), name) { send(Action.LoadTapped(offer.id)) }
        is PhoneModelState.Loading -> Press(stringResource(R.string.settings_phone_models_pause), name) { send(Action.PauseTapped(offer.id)) }
        is PhoneModelState.Paused -> Press(stringResource(R.string.settings_phone_models_resume), name) { send(Action.ResumeTapped(offer.id)) }
        PhoneModelState.Ready -> if (!isInUse) Press(stringResource(R.string.settings_phone_models_use), name, onClick = use)
        is PhoneModelState.Failed -> FailureButton(now.failure, offer, send)
        PhoneModelState.Checking -> Unit
    }
    val removes = (now as? PhoneModelState.Failed)?.failure?.action == PhoneFailureAction.Remove
    if (now != PhoneModelState.None && !removes) {
        Press(stringResource(CoreR.string.common_delete), name, isDestructive = true) { send(Action.DeleteTapped(offer.id)) }
    }
}

@Composable
private fun FailureButton(failure: PhoneModelFailure, offer: PhoneModelOffer, send: (Action) -> Unit) {
    val links = LocalUriHandler.current
    Press(failure.actionTitle, offer.card.name) {
        when (val action = failure.action) {
            PhoneFailureAction.TryAgain -> send(Action.LoadTapped(offer.id))
            PhoneFailureAction.UseMobileData -> send(Action.MobileDataAllowed(offer.id))
            is PhoneFailureAction.OpenPage -> runCatching { links.openUri(phoneModelPage(action.repo)) }
            PhoneFailureAction.Remove -> send(Action.RemoveTapped(offer.id))
        }
    }
    // The terms are accepted on the website, and then the download is asked for again here.
    if (failure is PhoneModelFailure.Gated) Press(stringResource(CoreR.string.common_try_again), offer.card.name) { send(Action.LoadTapped(offer.id)) }
}

@Composable
private fun badge(state: PhoneModelState, isInUse: Boolean): String? = when (state) {
    PhoneModelState.Ready -> stringResource(if (isInUse) R.string.settings_phone_models_in_use else R.string.settings_phone_models_ready)
    is PhoneModelState.Paused -> stringResource(R.string.settings_phone_models_paused)
    PhoneModelState.Checking -> stringResource(R.string.settings_phone_models_checking)
    is PhoneModelState.Loading, is PhoneModelState.Failed, PhoneModelState.None -> null
}

/** "Alibaba · China · 2.7 GB". An unknown country is left out rather than guessed. */
private fun modelLine(card: PhoneModelCard): String =
    listOf(card.maker, card.country, PhoneBytes.text(card.bytes)).filter { it.isNotEmpty() }.joinToString(" · ")

@Composable
private fun spaceLine(state: State): String {
    if (state.usedBytes <= 0) return stringResource(R.string.settings_phone_models_space_none)
    val used = PhoneBytes.text(state.usedBytes)
    val free = state.freeBytes ?: return stringResource(R.string.settings_phone_models_space_used, used)
    return stringResource(R.string.settings_phone_models_space, used, PhoneBytes.text(free))
}

// MARK: The questions

@Composable
private fun Questions(state: State, send: (Action) -> Unit) {
    state.askingMobile?.let { offer ->
        OpenCodeAlertDialog(
            onDismissRequest = { send(Action.MobileDataRefused) },
            title = { Text(stringResource(R.string.settings_phone_models_mobile_title)) },
            text = { Text(stringResource(R.string.settings_phone_models_mobile_message, offer.card.name, PhoneBytes.text(offer.card.bytes))) },
            confirmButton = {
                TextButton(onClick = { send(Action.MobileDataAllowed(offer.id)) }) { Text(stringResource(R.string.settings_phone_models_download)) }
            },
            dismissButton = {
                TextButton(onClick = { send(Action.MobileDataRefused) }) { Text(stringResource(R.string.settings_phone_models_wait_wifi)) }
            },
        )
    }
    state.confirmingDelete?.let { offer ->
        val bytes = state.savedBytes(offer.id)
        OpenCodeAlertDialog(
            onDismissRequest = { send(Action.DeleteCancelled) },
            title = { Text(stringResource(R.string.settings_phone_models_delete_title)) },
            text = {
                Text(
                    if (bytes > 0) {
                        stringResource(R.string.settings_phone_models_delete_message, PhoneBytes.text(bytes))
                    } else {
                        stringResource(R.string.settings_phone_models_delete_message_empty)
                    },
                )
            },
            confirmButton = {
                TextButton(onClick = { send(Action.DeleteConfirmed(offer.id)) }) {
                    Text(stringResource(CoreR.string.common_delete), color = OpenCodeTheme.colors.destructive)
                }
            },
            dismissButton = {
                TextButton(onClick = { send(Action.DeleteCancelled) }) { Text(stringResource(R.string.settings_phone_models_keep)) }
            },
        )
    }
}

// MARK: A found model's files

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun FilesSheet(state: State, hit: PhoneModelHit, send: (Action) -> Unit) {
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    ModalBottomSheet(
        onDismissRequest = { send(Action.DetailsDismissed) },
        sheetState = sheet,
        containerColor = OpenCodeTheme.colors.groupedCanvas,
        dragHandle = { OpenCodeSheetHandle() },
        shape = OpenCodeShape.sheetTop,
    ) {
        TrayHeader(
            title = hit.title,
            subtitle = null,
            onClose = { scope.launch { sheet.hide() }.invokeOnCompletion { send(Action.DetailsDismissed) } },
        )
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            val details = state.details
            val error = state.detailsError
            when {
                state.isLoadingDetails -> SettingsSection { Busy(stringResource(R.string.settings_phone_models_files_checking)) }
                error != null -> SettingsSection {
                    Lines {
                        Text(error, style = SettingsText.title, color = OpenCodeTheme.colors.text)
                        Buttons { Press(stringResource(CoreR.string.common_try_again)) { send(Action.HitTapped(hit)) } }
                    }
                }
                details != null -> Files(state, details, send)
            }
            if (hit.isGated && !state.isLoadingDetails) GatedSection(state, hit.repo, send)
        }
    }
}

@Composable
private fun Files(state: State, details: PhoneModelDetails, send: (Action) -> Unit) {
    val files = details.filesInOrder
    SettingsSection(
        header = stringResource(R.string.settings_phone_models_files),
        footer = footerText(state.prepareError ?: stringResource(R.string.settings_phone_models_files_more, ThisDevice.name)),
    ) {
        if (files.isEmpty()) Lines { Small(stringResource(R.string.settings_phone_models_files_none, ThisDevice.name)) }
        files.forEachIndexed { index, file ->
            if (index > 0) SettingsDivider()
            val verdict = when (file.verdict) {
                PhoneModelVerdict.Well ->
                    if (index == 0) stringResource(R.string.settings_phone_models_fits, ThisDevice.name) else stringResource(R.string.settings_phone_models_runs_well)
                PhoneModelVerdict.Slowly, PhoneModelVerdict.No -> file.verdict.title
            }
            SettingsRowFrame {
                Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text("${PhoneBytes.text(file.bytes)} · $verdict", style = SettingsText.title, color = OpenCodeTheme.colors.text)
                    Small(file.name)
                }
                when {
                    file.verdict == PhoneModelVerdict.No -> Unit
                    state.preparingFile == file.id -> Spinner()
                    else -> Press(stringResource(R.string.settings_phone_models_download), file.name, enabled = state.preparingFile == null) {
                        send(Action.FileTapped(file))
                    }
                }
            }
        }
    }
}

@Composable
private fun GatedSection(state: State, repo: String, send: (Action) -> Unit) {
    val links = LocalUriHandler.current
    SettingsSection(
        header = stringResource(R.string.settings_phone_models_key_asked),
        footer = footerText(stringResource(R.string.settings_phone_models_key_more, ThisDevice.name)),
    ) {
        Lines {
            Small(stringResource(R.string.settings_phone_models_key_gated))
            Buttons { Press(stringResource(R.string.settings_phone_models_open_page)) { runCatching { links.openUri(phoneModelPage(repo)) } } }
            KeyField(state, send)
        }
    }
}

/** The key is a credential: what is typed stays in the field and goes to the keychain, and screenshots leave it out. */
@Composable
private fun KeyField(state: State, send: (Action) -> Unit) {
    var key by remember { mutableStateOf("") }
    HidesFromScreenshots()
    OpenCodeTextField(
        value = key,
        onValueChange = {
            key = it
            send(Action.KeyEdited(it))
        },
        modifier = Modifier.fillMaxWidth(),
        label = stringResource(R.string.settings_phone_models_key_field),
        placeholder = if (state.isKeySaved) stringResource(R.string.settings_phone_models_key_saved) else null,
        singleLine = true,
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Done),
    )
    state.keyCheck?.let { Small(it.words) }
    Buttons {
        Press(stringResource(R.string.settings_phone_models_key_check), enabled = state.isKeySaved && !state.isCheckingKey) { send(Action.KeyCheckTapped) }
        if (state.isKeySaved) {
            Press(stringResource(R.string.settings_phone_models_remove), stringResource(R.string.settings_phone_models_key_field), isDestructive = true) {
                key = ""
                send(Action.KeyEdited(""))
            }
        }
        if (state.isCheckingKey) Spinner()
    }
}

// MARK: Small parts

/** A row of several lines, with a row's own sides. */
@Composable
private fun Lines(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Column(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) { content() }
}

@Composable
private fun Small(text: String) {
    Text(text, style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
}

@Composable
private fun Spinner() = CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)

@Composable
private fun Busy(text: String, padded: Boolean = true) {
    Row(
        Modifier
            .fillMaxWidth()
            .then(if (padded) Modifier.padding(horizontal = 16.dp).heightIn(min = 56.dp) else Modifier.heightIn(min = 48.dp))
            .semantics(mergeDescendants = true) {},
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Spinner()
        Small(text)
    }
}

/** Text buttons in a row that wraps with large text; the first one's words stand under the row's. */
@Composable
private fun Buttons(content: @Composable () -> Unit) {
    FlowRow(itemVerticalAlignment = Alignment.CenterVertically) { content() }
}

/** [about] is what TalkBack says after the word: "Download Qwen3.5 4B". */
@Composable
private fun Press(text: String, about: String? = null, isDestructive: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) {
    val spoken = about?.let { stringResource(R.string.settings_phone_models_button_for, text, it) }
    TextButton(
        onClick = onClick,
        enabled = enabled,
        // The word stands on the text's own edge.
        contentPadding = PaddingValues(end = 24.dp),
        modifier = Modifier.heightIn(min = 48.dp).then(if (spoken == null) Modifier else Modifier.semantics { contentDescription = spoken }),
    ) {
        val color = if (isDestructive) OpenCodeTheme.colors.destructive else MaterialTheme.colorScheme.primary
        Text(text, style = SettingsText.title, color = if (enabled) color else OpenCodeTheme.colors.tertiaryText)
    }
}
