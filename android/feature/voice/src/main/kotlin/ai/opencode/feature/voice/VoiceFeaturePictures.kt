package ai.opencode.feature.voice

import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.server.model.OpenCodeOutgoingAttachment

// A picture in the message box while a call is on goes with the next spoken request, as it would with a typed one:
// the session's agent sees it. The voice model does not, and is told so (iOS `VoiceFeature+Pictures.swift`).

internal val VoiceFeature.State.waitingPictures: List<OpenCodeOutgoingAttachment>
    get() = pictures.filterNot { it.id in picturesOnTheirWay }

/** The state once a request carries [waitingPictures]: a second one said meanwhile doesn't carry them again. */
internal fun VoiceFeature.State.takingPictures(): VoiceFeature.State =
    if (pictures.isEmpty()) this else copy(picturesOnTheirWay = picturesOnTheirWay + pictures.map { it.id })

internal fun picturesChanged(
    state: VoiceFeature.State,
    pictures: List<OpenCodeOutgoingAttachment>,
): Reduced<VoiceFeature.State, VoiceFeature.Action> {
    val next = state.copy(pictures = pictures, picturesOnTheirWay = state.picturesOnTheirWay intersect pictures.map { it.id }.toSet())
    return Reduced(next, if (next.waitingPictures.size == state.waitingPictures.size) Effect.none() else updateAttachedInstructions(next))
}

/** Sent, they leave the message box; refused, they wait there for the next request. */
internal fun picturesSettled(state: VoiceFeature.State, ids: Set<String>, sent: Boolean): Reduced<VoiceFeature.State, VoiceFeature.Action> {
    val next = state.copy(picturesOnTheirWay = state.picturesOnTheirWay - ids)
    if (!sent) return Reduced(next)
    val left = next.copy(pictures = next.pictures.filterNot { it.id in ids })
    return Reduced(
        left,
        Effect.merge(
            Effect.send(VoiceFeature.Action.Delegate(VoiceFeature.DelegateAction.PicturesSent(ids))),
            updateAttachedInstructions(left),
        ),
    )
}
