package ai.opencode.feature.session

import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.cancellable
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionFeature.CancelID
import ai.opencode.feature.session.SessionFeature.State
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.model.PushedWork

/** The card's work: never while the agent is at it, and not after the person put it away. */
internal val State.shownPushedWork: PushedWork?
    get() {
        val newest = pushedWork?.items?.firstOrNull() ?: return null
        return pushedWork.takeIf { !isBusy && newest.sessionID == session?.id && closedPushed != newest }
    }

internal fun SessionFeature.reducePushed(state: State, action: Action): Reduced<State, Action>? = when (action) {
    Action.PushedWorkRequested -> {
        val sessionID = state.session?.id
        if (sessionID == null || state.isBusy) {
            Reduced(state)
        } else {
            val server = state.server
            val client = openCodeClient
            val known = state.pushedWork.takeIf { it?.items?.firstOrNull()?.sessionID == sessionID }
            Reduced(
                state.copy(pushedWork = known),
                Effect.run<Action> { send ->
                    // A computer that can't answer now leaves the last word standing.
                    val work = try {
                        client.pushedWork(server, sessionID)
                    } catch (_: OpenCodeClientError) {
                        return@run
                    }
                    send(Action.PushedWorkLoaded(sessionID, work))
                }.cancellable(CancelID.Pushed, cancelInFlight = true),
            )
        }
    }

    is Action.PushedWorkLoaded -> Reduced(if (state.session?.id == action.sessionID) state.copy(pushedWork = action.work) else state)

    is Action.PushedLinkTapped -> {
        val openURL = openURL
        Reduced(state, Effect.run { openURL.open(action.url) })
    }

    Action.PushedCardClosed -> Reduced(state.copy(closedPushed = state.pushedWork?.items?.firstOrNull()))

    else -> null
}
