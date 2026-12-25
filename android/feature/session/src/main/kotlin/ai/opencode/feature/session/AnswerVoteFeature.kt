// OpenRho origin: new file for the thumbs under an answer.
package ai.opencode.feature.session

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.rhobear.AnswerNote
import ai.opencode.server.rhobear.RhobearAccountClient
import ai.opencode.server.rhobear.RhobearAccountError
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext

/** Under a thumb down: what was wrong, sent to RHOBEAR when its own model wrote the answer, and Try Again. */
class AnswerVoteFeature : Reducer<AnswerVoteFeature.State, AnswerVoteFeature.Action> {
    /** One of RHOBEAR's own models, as the cloud knows it and as the person does. */
    data class Model(val id: String, val name: String)

    enum class Sending { Idle, Underway, Sent, Failed }

    data class State(
        val answer: String,
        /** Null when nobody would hear it: another maker's model, or no RHOBEAR account on this phone. Then the thumb stays here. */
        val model: Model?,
        val reason: String = "",
        val includesAnswer: Boolean = false,
        val sending: Sending = Sending.Idle,
    ) {
        val answerFits: Boolean get() = AnswerNote.text(reason, answer).length <= AnswerNote.LIMIT
        val note: String get() = AnswerNote.text(reason, answer.takeIf { includesAnswer && answerFits })
        val canSend: Boolean get() = model != null && note.isNotEmpty() && sending != Sending.Underway && sending != Sending.Sent
    }

    sealed interface Action {
        data class ReasonChanged(val reason: String) : Action
        data class IncludeChanged(val includes: Boolean) : Action
        data object SendTapped : Action
        data class SendFinished(val arrived: Boolean) : Action
        /** The session's own: it asks the model again. */
        data object TryAgainTapped : Action
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        is Action.ReasonChanged ->
            Reduced(if (state.sending == Sending.Underway) state else state.copy(reason = action.reason.take(AnswerNote.REASON_LIMIT)))
        is Action.IncludeChanged -> Reduced(if (state.sending == Sending.Underway) state else state.copy(includesAnswer = action.includes))
        Action.SendTapped -> send(state)
        is Action.SendFinished -> Reduced(state.copy(sending = if (action.arrived) Sending.Sent else Sending.Failed))
        Action.TryAgainTapped -> Reduced(state)
    }

    private fun send(state: State): Reduced<State, Action> {
        val model = state.model
        if (model == null || !state.canSend) return Reduced(state)
        val account = shared(ServerSharedKeys.rhobearAccount).value ?: return Reduced(state.copy(sending = Sending.Failed))
        val cloud = dependency(RhobearAccountClient)
        val note = state.note
        return Reduced(
            state.copy(sending = Sending.Underway),
            Effect.run { send ->
                val arrived = try {
                    // Once sent it finishes, even if the sheet goes.
                    withContext(NonCancellable) { cloud.note(account, model.id, note) }
                    true
                } catch (_: RhobearAccountError) {
                    false
                }
                send(Action.SendFinished(arrived))
            },
        )
    }

    companion object {
        /** The message Try Again sends. The answer's first line says which one is meant: an older one can be voted on too. */
        fun retryPrompt(words: String, answer: String, reason: String): String =
            listOf(words, "> " + answer.trim().lineSequence().first().take(200), reason.trim()).filter { it.isNotEmpty() }.joinToString("\n\n")
    }
}
