package ai.opencode.feature.session

import ai.opencode.core.haptics.Haptic
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.strings.localized
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.server.OpenCodeClientError
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes

/** Answer Now, Think Less and Keep Going under a thought that has gone on for [AFTER]. Asked once per thought. */
data class ThinkingOffer(val thoughtID: String, val canThinkLess: Boolean, val isAnswered: Boolean = false) {
    companion object {
        val AFTER: Duration = 3.minutes
    }
}

/** A lower level than the one in use, as the server counts them: from least to most thinking. */
internal val SessionFeature.State.canThinkLess: Boolean
    get() {
        val inUse = session?.model ?: currentModel ?: return false
        val model = models.firstOrNull { it.ref.sameModel(inUse) } ?: return false
        val level = inUse.variant?.takeUnless { it == "default" } ?: model.defaultVariant ?: return false
        return model.variants.indexOf(level) > 0
    }

/** Null: the action passes on. */
internal fun SessionFeature.reduceThinkingOffer(state: SessionFeature.State, action: Action): Reduced<SessionFeature.State, Action>? = when (action) {
    is Action.ThinkingRanLong ->
        if (!state.isRunning || state.thinkingOffer?.thoughtID == action.thoughtID || !openCodeClient.takesThinkingAsks(state.server)) Reduced(state)
        else Reduced(state.copy(thinkingOffer = ThinkingOffer(action.thoughtID, state.canThinkLess)))
    is Action.ThinkingAskTapped -> thinkingAskTapped(state, action)
    is Action.ThinkingAskFailed -> {
        val offer = state.thinkingOffer
        if (state.session?.id != action.sessionID || offer?.thoughtID != action.thoughtID) {
            Reduced(state)
        } else {
            haptics.play(Haptic.error)
            Reduced(appendInfo(state.copy(thinkingOffer = offer.copy(isAnswered = false)), localized(R.string.session_thinking_ask_failed)))
        }
    }
    else -> null
}

private fun SessionFeature.thinkingAskTapped(state: SessionFeature.State, action: Action.ThinkingAskTapped): Reduced<SessionFeature.State, Action> {
    val offer = state.thinkingOffer
    val sessionID = state.session?.id
    if (sessionID == null || offer == null || offer.thoughtID != action.thoughtID || offer.isAnswered || state.isInterrupting) return Reduced(state)
    val next = state.copy(thinkingOffer = offer.copy(isAnswered = true))
    val ask = action.ask ?: return Reduced(next)
    val client = openCodeClient
    val server = state.server
    return Reduced(
        next,
        Effect.run { send ->
            // False means the thought was over by then: the answer is already coming.
            try {
                client.askThinking(server, sessionID, ask)
            } catch (_: OpenCodeClientError) {
                send(Action.ThinkingAskFailed(sessionID, action.thoughtID))
            }
        },
    )
}
