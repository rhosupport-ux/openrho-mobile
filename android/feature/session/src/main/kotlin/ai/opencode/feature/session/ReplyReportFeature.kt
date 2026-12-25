// OpenRho origin: new file for Report This Reply.
package ai.opencode.feature.session

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.server.model.OpenCodeModelRef
import ai.opencode.server.model.OpenCodeTranscriptItem
import ai.opencode.server.rhobear.ReplyReport
import ai.opencode.server.rhobear.ReplyReportClient
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext

/** Reporting one AI reply to RHOBEAR, from the reply itself and without leaving the app. */
class ReplyReportFeature : Reducer<ReplyReportFeature.State, ReplyReportFeature.Action> {
    data class State(
        val reply: String,
        /** The model that wrote the reply, shown and sent with it; null when it isn't known. */
        val model: String?,
        val reason: ReplyReport.Reason? = null,
        val note: String = "",
        val isSending: Boolean = false,
        /** No confirmation came, so it may have arrived. Sending again is right: a second copy costs RHOBEAR less than a missed report. */
        val failed: Boolean = false,
        /** RHOBEAR's reference, once it has the report. */
        val reference: String? = null,
    ) {
        val sentReply: String get() = ReplyReport.sentReply(reply)
        val canSend: Boolean get() = reason != null && !isSending && reference == null
    }

    sealed interface Action {
        data class ReasonPicked(val reason: ReplyReport.Reason) : Action
        data class NoteChanged(val note: String) : Action
        data object SendTapped : Action
        data class Sent(val reference: String) : Action
        data object SendFailed : Action
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        is Action.ReasonPicked -> Reduced(if (state.isSending) state else state.copy(reason = action.reason))
        is Action.NoteChanged -> Reduced(if (state.isSending) state else state.copy(note = action.note.take(ReplyReport.NOTE_LIMIT)))
        Action.SendTapped -> {
            val reason = state.reason
            if (reason == null || !state.canSend) {
                Reduced(state)
            } else {
                val client = dependency(ReplyReportClient)
                val report = ReplyReport(reason, state.reply, state.model, state.note)
                Reduced(
                    state.copy(isSending = true, failed = false),
                    Effect.run { send ->
                        val reference = try {
                            // Once sent it finishes, even if the session under the sheet changes.
                            withContext(NonCancellable) { client.send(report) }
                        } catch (cancellation: CancellationException) {
                            throw cancellation
                        } catch (_: Exception) {
                            null
                        }
                        send(if (reference == null) Action.SendFailed else Action.Sent(reference))
                    },
                )
            }
        }
        is Action.Sent -> Reduced(state.copy(isSending = false, reference = action.reference))
        Action.SendFailed -> Reduced(state.copy(isSending = false, failed = true))
    }
}

/** The model that wrote [replyID]: a later switch names the one before it, otherwise it is the session's own. A model picked for the next message isn't it. */
internal fun SessionFeature.State.modelName(replyID: String): String? = writer(replyID)?.let { modelPicker.copy(currentModel = it).currentModelName }

internal fun SessionFeature.State.writer(replyID: String): OpenCodeModelRef? {
    val reply = items.indexOfLast { it.id == replyID }
    val before = items.drop(reply + 1).firstNotNullOfOrNull { (it as? OpenCodeTranscriptItem.ModelSwitch)?.previous }.takeIf { reply >= 0 }
    return before ?: session?.model ?: currentModel.takeIf { pendingModel == null }
}
