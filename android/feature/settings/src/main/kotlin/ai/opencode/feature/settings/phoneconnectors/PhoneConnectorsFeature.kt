package ai.opencode.feature.settings.phoneconnectors

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.local.PhoneConnectorCard
import ai.opencode.local.PhoneConnectorProblem
import ai.opencode.local.ThisPhone
import kotlinx.coroutines.CancellationException

/** What the page asks of the connectors on this phone. Every change answers with the whole list as it is then. */
data class PhoneConnectorsClient(
    val all: suspend () -> List<PhoneConnectorCard> = { emptyList() },
    /** Address and, where the maker gave one, a key. */
    val add: suspend (String, String) -> PhoneConnectorsAnswer = { _, _ -> PhoneConnectorsAnswer.Success(emptyList()) },
    val renew: suspend (String) -> PhoneConnectorsAnswer = { PhoneConnectorsAnswer.Success(emptyList()) },
    /** Connector, tool, on or off. */
    val turn: suspend (String, String, Boolean) -> PhoneConnectorsAnswer = { _, _, _ -> PhoneConnectorsAnswer.Success(emptyList()) },
    val remove: suspend (String) -> PhoneConnectorsAnswer = { PhoneConnectorsAnswer.Success(emptyList()) },
    /** Whether a model that can use tools is on this phone. */
    val hasModel: suspend () -> Boolean = { true },
) {
    /** Our own connector is signed in with the RHOBEAR account, so it leaves the phone with it. */
    suspend fun forgetOurs() {
        for (card in all()) if (card.isOurs) remove(card.id)
    }

    companion object Key : DependencyKey<PhoneConnectorsClient> {
        override val liveValue: PhoneConnectorsClient by lazy {
            val phone = dependency(ThisPhone)
            val book = phone.connectors
            suspend fun after(change: suspend () -> Unit): PhoneConnectorsAnswer = try {
                change()
                PhoneConnectorsAnswer.Success(book.all())
            } catch (error: CancellationException) {
                throw error
            } catch (error: Throwable) {
                PhoneConnectorsAnswer.Failure(PhoneConnectorProblem(error))
            }
            PhoneConnectorsClient(
                all = { book.all() },
                add = { address, key -> after { book.add(address, key) } },
                renew = { id -> after { book.renew(id) } },
                turn = { id, tool, on -> after { book.turn(tool, on, id) } },
                remove = { id -> after { book.remove(id) } },
                hasModel = { phone.library.ready().any { it.usesTools } },
            )
        }

        override val testValue = PhoneConnectorsClient()
    }
}

/** An answer or the reason there is none. Kotlin's Result holds a Throwable, which a page can't show. */
sealed interface PhoneConnectorsAnswer {
    data class Success(val cards: List<PhoneConnectorCard>) : PhoneConnectorsAnswer
    data class Failure(val problem: PhoneConnectorProblem) : PhoneConnectorsAnswer
}

/** Settings › Connectors on this phone (iOS PhoneConnectorsFeature). */
class PhoneConnectorsFeature : Reducer<PhoneConnectorsFeature.State, PhoneConnectorsFeature.Action> {
    data class State(
        val cards: List<PhoneConnectorCard> = emptyList(),
        val hasModel: Boolean = true,
        val address: String = "",
        val key: String = "",
        val showsKey: Boolean = false,
        /** What is on its way: a connector's id, or [ADDING]. */
        val working: String? = null,
        val problem: String? = null,
        val confirmingRemove: PhoneConnectorCard? = null,
    ) {
        val hasOurs: Boolean get() = cards.any { it.isOurs }
        val on: Int get() = cards.sumOf { it.on.size }
        val canAdd: Boolean get() = working == null && address.trim().isNotEmpty()

        companion object {
            const val ADDING = "adding"
        }
    }

    sealed interface Action {
        data object Task : Action
        data class Read(val cards: List<PhoneConnectorCard>, val hasModel: Boolean) : Action
        data class AddressChanged(val address: String) : Action
        data class KeyChanged(val key: String) : Action
        data object KeyShown : Action
        data object AddTapped : Action
        data object OursTapped : Action
        data class ToolTapped(val id: String, val tool: String, val on: Boolean) : Action
        data class RenewTapped(val id: String) : Action
        data class RemoveTapped(val id: String) : Action
        data object RemoveConfirmed : Action
        data object RemoveCancelled : Action
        data class Changed(val answer: PhoneConnectorsAnswer) : Action
        data object CancelTapped : Action
        data object Disappeared : Action
    }

    private enum class CancelID { Change }

    override fun reduce(state: State, action: Action): Reduced<State, Action> {
        val client = dependency(PhoneConnectorsClient)
        return when (action) {
            Action.Task -> Reduced(
                state,
                Effect.run<Action> { send -> send(Action.Read(client.all(), client.hasModel())) },
            )

            is Action.Read -> Reduced(state.copy(cards = action.cards, hasModel = action.hasModel))

            is Action.AddressChanged -> Reduced(state.copy(address = action.address))
            is Action.KeyChanged -> Reduced(state.copy(key = action.key))
            Action.KeyShown -> Reduced(state.copy(showsKey = true))

            Action.AddTapped -> {
                if (!state.canAdd) return Reduced(state)
                add(state.address, key = if (state.showsKey) state.key.trim() else "", state)
            }

            Action.OursTapped -> {
                if (state.working != null || state.hasOurs) return Reduced(state)
                add(PhoneConnectorCard.OURS, key = "", state)
            }

            is Action.ToolTapped -> {
                if (state.working != null) return Reduced(state)
                change(action.id, state) { client.turn(action.id, action.tool, action.on) }
            }

            is Action.RenewTapped -> {
                if (state.working != null) return Reduced(state)
                change(action.id, state) { client.renew(action.id) }
            }

            is Action.RemoveTapped -> Reduced(state.copy(confirmingRemove = state.cards.firstOrNull { it.id == action.id }))
            Action.RemoveCancelled -> Reduced(state.copy(confirmingRemove = null))
            Action.RemoveConfirmed -> {
                val id = state.confirmingRemove?.id
                if (id == null || state.working != null) return Reduced(state)
                change(id, state.copy(confirmingRemove = null)) { client.remove(id) }
            }

            is Action.Changed -> {
                val added = state.working == State.ADDING
                val next = state.copy(working = null)
                when (val answer = action.answer) {
                    is PhoneConnectorsAnswer.Success -> Reduced(
                        if (added) next.copy(cards = answer.cards, address = "", key = "", showsKey = false)
                        else next.copy(cards = answer.cards),
                    )
                    is PhoneConnectorsAnswer.Failure -> Reduced(next.copy(problem = answer.problem.words))
                }
            }

            // A closed sign-in page says nothing, so the wait for it ends by hand.
            Action.CancelTapped -> Reduced(state.copy(working = null), Effect.cancel(CancelID.Change))

            Action.Disappeared -> Reduced(
                state.copy(working = null, key = ""),
                Effect.cancel(CancelID.Change),
            )
        }
    }

    private fun add(address: String, key: String, state: State): Reduced<State, Action> =
        change(State.ADDING, state) { dependency(PhoneConnectorsClient).add(address, key) }

    private fun change(what: String, state: State, work: suspend () -> PhoneConnectorsAnswer): Reduced<State, Action> = Reduced(
        state.copy(working = what, problem = null),
        Effect.run<Action> { send -> send(Action.Changed(work())) }.cancellable(CancelID.Change, cancelInFlight = true),
    )
}