package ai.opencode.feature.settings.phonemodels

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.phone.PhoneModelFailure
import ai.opencode.phone.PhoneModelHit
import ai.opencode.phone.PhoneModelState
import ai.opencode.phone.PhoneModelVerdict

/**
 * Settings › Models on this phone (iOS `PhoneModelsFeature`): what answers on the phone itself, how far each
 * download is, what else would fit here, and a search of Hugging Face.
 */
class PhoneModelsFeature : Reducer<PhoneModelsFeature.State, PhoneModelsFeature.Action> {
    data class State(
        val canRun: Boolean = true,
        val catalog: List<PhoneModelOffer> = emptyList(),
        /** Each model's state as last reported, by card id. */
        val states: Map<String, PhoneModelState> = emptyMap(),
        /** A model that waits for its turn, with the name of the one it waits for. */
        val waitsFor: Map<String, String> = emptyMap(),
        val usedBytes: Long = 0,
        val freeBytes: Long? = null,
        val link: PhoneLink = PhoneLink.WiFi,
        val inUse: String? = null,
        val isReading: Boolean = false,
        /** From the page opening until it leaves: one read and one stream. */
        val isOpen: Boolean = false,

        /** Waits on the person's one yes to mobile data. */
        val askingMobile: PhoneModelOffer? = null,
        /** The person said yes to mobile data for these, for this visit. */
        val allowedMobile: Set<String> = emptySet(),
        /** Asked to delete, before they confirm. */
        val confirmingDelete: PhoneModelOffer? = null,
        /** A success, said once: a model is ready, or its room is back. */
        val note: String? = null,

        val searchText: String = "",
        val searchResults: List<PhoneModelHit> = emptyList(),
        val isSearching: Boolean = false,
        val searchError: String? = null,
        val hasSearched: Boolean = false,

        val detailsFor: PhoneModelHit? = null,
        val details: PhoneModelDetails? = null,
        val isLoadingDetails: Boolean = false,
        val detailsError: String? = null,
        /** The found file whose card is being made. */
        val preparingFile: String? = null,
        val prepareError: String? = null,

        /** The person's own Hugging Face key is in the phone's keychain. The key itself never stands in the state. */
        val isKeySaved: Boolean = false,
        val showsKeyField: Boolean = false,
        val keyCheck: PhoneKeyCheck? = null,
        val isCheckingKey: Boolean = false,
    ) {
        fun offer(id: String): PhoneModelOffer? = catalog.firstOrNull { it.id == id }

        fun stateOf(id: String): PhoneModelState = states[id] ?: PhoneModelState.None

        /** Every model the person started: ready, downloading, paused, being checked, or failed. */
        val onPhone: List<PhoneModelOffer> get() = catalog.filter { stateOf(it.id) != PhoneModelState.None }

        /** What nothing has started yet, for one verdict. */
        fun offered(verdict: PhoneModelVerdict): List<PhoneModelOffer> =
            catalog.filter { it.verdict == verdict && !it.isVoice && stateOf(it.id) == PhoneModelState.None }

        /** The voices that nothing has started yet. */
        val offeredVoices: List<PhoneModelOffer> get() = catalog.filter { it.isVoice && stateOf(it.id) == PhoneModelState.None }

        /** What this model takes now: all of it when ready, the part that arrived when loading or paused. */
        fun savedBytes(id: String): Long = when (val state = stateOf(id)) {
            PhoneModelState.Ready, PhoneModelState.Checking -> offer(id)?.card?.bytes ?: 0
            is PhoneModelState.Loading -> state.done
            is PhoneModelState.Paused -> state.done
            PhoneModelState.None, is PhoneModelState.Failed -> 0
        }

        val query: String get() = searchText.trim()

        /** One letter is not a search. */
        val showsSearchHint: Boolean get() = query.length == 1
    }

    sealed interface Action {
        data object Task : Action
        data object Disappeared : Action
        data class Read(
            val catalog: List<PhoneModelOffer>,
            val usedBytes: Long,
            val freeBytes: Long,
            val link: PhoneLink,
            val inUse: String?,
        ) : Action
        data class StatesRead(val now: PhoneModelStates) : Action
        /** The network changed, or the person came back to the app: only the link is asked again. */
        data object LinkAsked : Action
        data class LinkRead(val link: PhoneLink) : Action
        data object NoteDismissed : Action

        data class LoadTapped(val id: String) : Action
        data class MobileDataAllowed(val id: String) : Action
        data object MobileDataRefused : Action
        data class PauseTapped(val id: String) : Action
        data class ResumeTapped(val id: String) : Action
        data class DeleteTapped(val id: String) : Action
        data class DeleteConfirmed(val id: String) : Action
        data object DeleteCancelled : Action
        data class Freed(val id: String, val name: String, val bytes: Long) : Action
        data class RemoveTapped(val id: String) : Action
        data class Removed(val id: String) : Action
        data class UseTapped(val id: String) : Action

        data class SearchTextChanged(val text: String) : Action
        data object SearchSubmitted : Action
        data class SearchFinished(val answer: PhoneAnswer<List<PhoneModelHit>, PhoneSearchFailure>) : Action
        data class HitTapped(val hit: PhoneModelHit) : Action
        data class DetailsFinished(val answer: PhoneAnswer<PhoneModelDetails, PhoneModelFailure>) : Action
        data object DetailsDismissed : Action
        /** A file's Download: make the card, keep it, and start the same load as every other model. */
        data class FileTapped(val file: PhoneModelFile) : Action
        data class FilePrepared(val answer: PhoneAnswer<PhoneModelOffer, PhoneModelFailure>) : Action

        data object KeyFieldShown : Action
        data class KeyEdited(val text: String) : Action
        data object KeyCheckTapped : Action
        data class KeyCheckFinished(val check: PhoneKeyCheck) : Action
    }

    private enum class CancelID { Read, Link, Search, Details, Found, Key }

    override fun reduce(state: State, action: Action): Reduced<State, Action> {
        val client = dependency(PhoneModelsClient)
        return when (action) {
            Action.Task -> {
                if (state.isOpen) return Reduced(state)
                val next = state.copy(
                    canRun = client.canRun(),
                    isOpen = true,
                    isReading = state.catalog.isEmpty(),
                    isKeySaved = !shared(SharedKeys.huggingFaceAPIKey).value.isNullOrEmpty(),
                )
                Reduced(next, read(client))
            }
            Action.Disappeared -> Reduced(
                state.copy(isOpen = false, isReading = false),
                Effect.merge(CancelID.entries.map { Effect.cancel(it) }),
            )
            is Action.Read -> Reduced(
                state.copy(
                    isReading = false,
                    catalog = action.catalog,
                    usedBytes = action.usedBytes,
                    freeBytes = action.freeBytes,
                    link = action.link,
                    inUse = action.inUse,
                ),
            )
            is Action.StatesRead -> {
                val next = statesRead(state, action.now)
                val first = next.inUse.takeIf { it != state.inUse } ?: return Reduced(next)
                Reduced(next, Effect.run { client.use(first) })
            }
            Action.LinkAsked -> Reduced(
                state,
                Effect.run<Action> { send -> send(Action.LinkRead(client.link())) }.cancellable(CancelID.Link, cancelInFlight = true),
            )
            is Action.LinkRead -> Reduced(state.copy(link = action.link))
            Action.NoteDismissed -> Reduced(state.copy(note = null))

            is Action.LoadTapped -> beginLoad(state, state.offer(action.id) ?: return Reduced(state), client)
            is Action.MobileDataAllowed -> {
                val offer = state.offer(action.id) ?: return Reduced(state.copy(askingMobile = null))
                beginLoad(state.copy(askingMobile = null, allowedMobile = state.allowedMobile + action.id), offer, client)
            }
            Action.MobileDataRefused -> Reduced(state.copy(askingMobile = null))
            is Action.PauseTapped -> {
                if (state.stateOf(action.id) !is PhoneModelState.Loading) return Reduced(state)
                Reduced(state, Effect.run { client.pause(action.id) })
            }
            is Action.ResumeTapped -> {
                if (state.stateOf(action.id) !is PhoneModelState.Paused) return Reduced(state)
                val offer = state.offer(action.id) ?: return Reduced(state)
                if (state.link == PhoneLink.Mobile) return beginLoad(state, offer, client)
                Reduced(state, Effect.run { client.resume(action.id) })
            }

            is Action.DeleteTapped -> {
                if (state.stateOf(action.id) == PhoneModelState.None) return Reduced(state)
                Reduced(state.copy(confirmingDelete = state.offer(action.id)))
            }
            Action.DeleteCancelled -> Reduced(state.copy(confirmingDelete = null))
            is Action.DeleteConfirmed -> {
                val next = state.copy(confirmingDelete = null)
                val offer = state.offer(action.id) ?: return Reduced(next)
                val bytes = state.savedBytes(action.id)
                Reduced(
                    next,
                    Effect.run { send ->
                        client.delete(offer.id)
                        send(Action.Freed(offer.id, offer.card.name, bytes))
                    },
                )
            }
            is Action.Freed -> Reduced(
                left(state, action.id).copy(
                    note = if (action.bytes > 0) {
                        localized(R.string.settings_phone_models_note_freed, action.name, PhoneBytes.text(action.bytes))
                    } else {
                        localized(R.string.settings_phone_models_note_deleted, action.name)
                    },
                    usedBytes = maxOf(0, state.usedBytes - action.bytes),
                    freeBytes = state.freeBytes?.plus(action.bytes),
                ),
            )
            is Action.RemoveTapped -> {
                if (state.stateOf(action.id) != PhoneModelState.Failed(PhoneModelFailure.Gone)) return Reduced(state)
                Reduced(
                    state,
                    Effect.run { send ->
                        client.delete(action.id)
                        send(Action.Removed(action.id))
                    },
                )
            }
            is Action.Removed -> Reduced(left(state, action.id))
            is Action.UseTapped -> {
                if (state.stateOf(action.id) != PhoneModelState.Ready) return Reduced(state)
                Reduced(state.copy(inUse = action.id), Effect.run { client.use(action.id) })
            }

            is Action.SearchTextChanged -> {
                val next = state.copy(searchText = action.text, isSearching = false)
                Reduced(
                    if (next.query.length >= 2) next else next.copy(searchResults = emptyList(), hasSearched = false, searchError = null),
                    Effect.cancel(CancelID.Search),
                )
            }
            Action.SearchSubmitted -> {
                val query = state.query
                if (query.length < 2) return Reduced(state)
                val next = state.copy(searchResults = emptyList(), searchError = null, hasSearched = false, isSearching = true)
                Reduced(
                    next,
                    Effect.run<Action> { send -> send(Action.SearchFinished(client.search(query))) }
                        .cancellable(CancelID.Search, cancelInFlight = true),
                )
            }
            is Action.SearchFinished -> {
                val next = state.copy(isSearching = false, hasSearched = true)
                Reduced(
                    when (val answer = action.answer) {
                        is PhoneAnswer.Success -> next.copy(searchResults = answer.value)
                        is PhoneAnswer.Failure -> next.copy(
                            searchError = answer.failure.words,
                            showsKeyField = state.showsKeyField || answer.failure == PhoneSearchFailure.WrongKey,
                        )
                    },
                )
            }
            is Action.HitTapped -> Reduced(
                state.copy(detailsFor = action.hit, details = null, detailsError = null, isLoadingDetails = true, prepareError = null),
                Effect.run<Action> { send -> send(Action.DetailsFinished(client.details(action.hit))) }
                    .cancellable(CancelID.Details, cancelInFlight = true),
            )
            is Action.DetailsFinished -> {
                val next = state.copy(isLoadingDetails = false)
                Reduced(
                    when (val answer = action.answer) {
                        is PhoneAnswer.Success -> next.copy(details = answer.value)
                        is PhoneAnswer.Failure -> next.copy(detailsError = answer.failure.pageWords)
                    },
                )
            }
            Action.DetailsDismissed -> Reduced(
                filesClosed(state),
                Effect.merge(Effect.cancel(CancelID.Details), Effect.cancel(CancelID.Found)),
            )
            is Action.FileTapped -> {
                val hit = state.detailsFor
                val details = state.details
                if (hit == null || details == null || state.preparingFile != null || action.file.verdict == PhoneModelVerdict.No) {
                    return Reduced(state)
                }
                Reduced(
                    state.copy(preparingFile = action.file.id, prepareError = null),
                    Effect.run<Action> { send -> send(Action.FilePrepared(client.addFound(hit, action.file, details.commit))) }
                        .cancellable(CancelID.Found, cancelInFlight = true),
                )
            }
            is Action.FilePrepared -> when (val answer = action.answer) {
                // The sheet closes, so the new row, and the mobile data question every model gets, are in view.
                is PhoneAnswer.Success -> {
                    val offer = answer.value
                    val closed = filesClosed(state)
                    beginLoad(if (closed.offer(offer.id) == null) closed.copy(catalog = closed.catalog + offer) else closed, offer, client)
                }
                is PhoneAnswer.Failure -> Reduced(state.copy(preparingFile = null, prepareError = answer.failure.pageWords))
            }

            Action.KeyFieldShown -> Reduced(state.copy(showsKeyField = true))
            is Action.KeyEdited -> {
                val key = action.text.trim().ifEmpty { null }
                val saved = shared(SharedKeys.huggingFaceAPIKey)
                if (key == saved.value) return Reduced(state)
                saved.set(key)
                Reduced(state.copy(isKeySaved = key != null, keyCheck = null, isCheckingKey = false), Effect.cancel(CancelID.Key))
            }
            Action.KeyCheckTapped -> {
                if (!state.isKeySaved) return Reduced(state)
                Reduced(
                    state.copy(isCheckingKey = true, keyCheck = null),
                    Effect.run<Action> { send -> send(Action.KeyCheckFinished(client.keyCheck())) }
                        .cancellable(CancelID.Key, cancelInFlight = true),
                )
            }
            is Action.KeyCheckFinished -> Reduced(state.copy(isCheckingKey = false, keyCheck = action.check))
        }
    }

    /** One read of everything the page needs, then the states as they change, in one effect so they keep their order. */
    private fun read(client: PhoneModelsClient): Effect<Action> = Effect.run<Action> { send ->
        send(Action.Read(client.catalog(), client.usedBytes(), client.freeBytes(), client.link(), client.inUse()))
        client.states().collect { send(Action.StatesRead(it)) }
    }.cancellable(CancelID.Read, cancelInFlight = true)

    private fun statesRead(state: State, now: PhoneModelStates): State {
        val next = state.copy(states = now.states, waitsFor = now.waitsFor)
        // A state the page has never seen is not a change: opening the page stays quiet.
        val ready = next.catalog.firstOrNull {
            now.states[it.id] == PhoneModelState.Ready && state.states[it.id].let { old -> old != null && old != PhoneModelState.Ready }
        }
        return next.copy(
            usedBytes = next.catalog.sumOf { next.savedBytes(it.id) },
            note = if (ready == null) state.note else localized(R.string.settings_phone_models_note_ready, ready.card.name),
            // The first model is the one that answers, without another tap.
            inUse = state.inUse ?: ready?.takeUnless { it.isVoice }?.id,
        )
    }

    /** The one way a model starts: no internet says so at once, mobile data asks once with the size. */
    private fun beginLoad(state: State, offer: PhoneModelOffer, client: PhoneModelsClient): Reduced<State, Action> {
        when (state.stateOf(offer.id)) {
            PhoneModelState.None, is PhoneModelState.Failed, is PhoneModelState.Paused -> Unit
            is PhoneModelState.Loading, PhoneModelState.Checking, PhoneModelState.Ready -> return Reduced(state)
        }
        val allowed = offer.id in state.allowedMobile
        if (state.link == PhoneLink.Mobile && !allowed) return Reduced(state.copy(askingMobile = offer))
        return Reduced(state, Effect.run { client.load(offer.card, allowed) })
    }

    /** A model's file is gone. A found one's card goes with it; one we offer can be got again. */
    private fun left(state: State, id: String): State {
        val isFound = state.offer(id)?.isFound == true
        return state.copy(
            catalog = if (isFound) state.catalog.filterNot { it.id == id } else state.catalog,
            states = if (isFound) state.states - id else state.states + (id to PhoneModelState.None),
            inUse = state.inUse.takeUnless { it == id },
        )
    }

    private fun filesClosed(state: State): State = state.copy(
        detailsFor = null,
        details = null,
        detailsError = null,
        isLoadingDetails = false,
        preparingFile = null,
        prepareError = null,
    )
}
