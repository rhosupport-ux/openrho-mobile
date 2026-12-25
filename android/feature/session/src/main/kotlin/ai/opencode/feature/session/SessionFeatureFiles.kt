package ai.opencode.feature.session

import ai.opencode.core.haptics.Haptic
import ai.opencode.core.store.PresentationAction
import ai.opencode.core.store.Reduced
import ai.opencode.feature.composer.AutocompleteItem
import ai.opencode.feature.composer.ComposerAutocompleteChip
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionFeature.State
import ai.opencode.server.model.OpenCodeAutocompleteFile

/** Files in the session's `…` menu: the session's own folder, and the file it hands to the message. */
internal fun SessionFeature.reduceFilesPage(state: State, action: Action): Reduced<State, Action>? = when (action) {
    Action.FilesPageTapped -> {
        val session = state.session
        if (session == null) {
            Reduced(state)
        } else {
            // From the Session sheet it replaces it, as Media does.
            Reduced(state.copy(activePicker = null, filesPage = FilesPageFeature.State(server = state.server, root = session.directory)))
        }
    }
    is Action.FilesPage -> when (val presented = action.action) {
        PresentationAction.Dismiss -> Reduced(state.copy(filesPage = null))
        is PresentationAction.Presented -> when (val inner = presented.action) {
            is FilesPageFeature.Action.Delegate -> when (val delegate = inner.delegate) {
                is FilesPageFeature.Delegate.AddToMessage -> addFileMention(delegate.file, state.copy(filesPage = null))
                FilesPageFeature.Delegate.Dismissed -> Reduced(state.copy(filesPage = null))
            }
            else -> Reduced(state)
        }
    }
    else -> null
}

/** Puts a file in the message the way choosing it from `@` does: its chip on its own word, with the caret after it. */
private fun SessionFeature.addFileMention(file: OpenCodeAutocompleteFile, state: State): Reduced<State, Action> {
    val chip = ComposerAutocompleteChip(item = AutocompleteItem.file(file), id = uuid.next())
    val separator = if (state.draft.isEmpty() || state.draft.last().isWhitespace()) "" else " "
    val draft = state.draft + separator + chip.token + " "
    val autocomplete = state.autocomplete.copy(chips = state.autocomplete.chips + chip).closePopover().setCaret(draft.length, draft.length)
    haptics.play(Haptic.tap)
    return Reduced(
        state.copy(
            draft = draft,
            autocomplete = autocomplete,
            composerFocusRequest = state.composerFocusRequest + 1,
        ),
    )
}
