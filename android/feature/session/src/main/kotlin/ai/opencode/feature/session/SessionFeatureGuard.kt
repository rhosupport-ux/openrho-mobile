package ai.opencode.feature.session

import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionFeature.State
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.model.GuardMode
import kotlinx.coroutines.CancellationException

internal fun SessionFeature.reduceGuard(state: State, action: Action): Reduced<State, Action>? {
    return when (action) {
        Action.GuardStateRequested -> {
            val sessionID = state.session?.id
            if (sessionID == null) {
                Reduced(state.copy(guardState = null, guardStateSessionID = null))
            } else {
                val server = state.server
                val client = openCodeClient
                Reduced(state, Effect.run { send ->
                    try {
                        send(Action.GuardStateLoaded(sessionID, Result.success(client.guardState(server, sessionID))))
                    } catch (cancellation: CancellationException) {
                        throw cancellation
                    } catch (error: OpenCodeClientError) {
                        send(Action.GuardStateLoaded(sessionID, Result.failure(error)))
                    }
                })
            }
        }

        is Action.GuardStateLoaded -> {
            if (state.session?.id != action.sessionID) {
                Reduced(state)
            } else {
                action.result.fold(
                    onSuccess = { value ->
                        Reduced(
                            state.copy(
                                guardState = value,
                                guardStateSessionID = value?.let { action.sessionID },
                            ),
                        )
                    },
                    onFailure = { Reduced(state) },
                )
            }
        }

        is Action.GuardModeTapped -> {
            val sessionID = state.session?.id
            val guardState = state.guardState
            if (
                sessionID == null || action.mode == GuardMode.Go || state.guardStateSessionID != sessionID ||
                guardState == null || guardState.now.mode == action.mode
            ) {
                Reduced(state)
            } else {
                val server = state.server
                val client = openCodeClient
                Reduced(state, Effect.run { send ->
                    try {
                        client.setGuardMode(server, sessionID, action.mode)
                        send(Action.GuardStateLoaded(sessionID, Result.success(client.guardState(server, sessionID))))
                    } catch (cancellation: CancellationException) {
                        throw cancellation
                    } catch (error: OpenCodeClientError) {
                        send(Action.GuardStateLoaded(sessionID, Result.failure(error)))
                    }
                })
            }
        }

        else -> null
    }
}
