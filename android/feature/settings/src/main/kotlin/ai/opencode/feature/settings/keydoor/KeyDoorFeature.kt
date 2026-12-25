package ai.opencode.feature.settings.keydoor

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.haptics.Haptic
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.core.ui.Celebration
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.keydoor.KeyDoor
import ai.opencode.server.keydoor.KeyDoorClient
import ai.opencode.server.keydoor.KeyDoorError
import ai.opencode.server.keydoor.KeyDoorKeys
import android.os.Build

/**
 * "Let This Phone Add Keys": how a phone that is only signed in to the account shows a computer who it is, so that it may
 * also read and change what the computer uses. The computer's QR code first; without a camera, six digits typed on the
 * computer and four typed here ([KeyDoor]).
 *
 * The keys are saved the moment the computer is proven, in this reducer and nowhere else. The person sees the success
 * only after the computer answered one sealed request of this phone.
 */
class KeyDoorFeature : Reducer<KeyDoorFeature.State, KeyDoorFeature.Action> {
    enum class Problem {
        /** What the camera read is some other code. */
        OtherCode,
        Unsupported,
        Closed,
        NotThatComputer,
        /** Three wrong tries. */
        WrongDigits,
        /** The computer didn't answer, or the relay couldn't reach it. */
        Unreachable,
        Other,
    }

    sealed interface Step {
        /** The camera, for the code on the computer's screen. */
        data object Scan : Step
        /** Asking the computer for the values behind the six digits. */
        data object Meeting : Step
        /** [digits] to type on the computer; the computer then shows four to type here. [left] tries after a wrong one. */
        data class Digits(val opening: KeyDoor.Opening, val digits: String, val left: Int? = null) : Step
        /** [done] of [STEPS] real steps. */
        data class Connecting(val done: Int) : Step
        data object Connected : Step
        data class Failed(val problem: Problem) : Step
    }

    data class State(
        val server: OpenCodeServer,
        val step: Step = Step.Scan,
        /** This phone is saved as known to the computer; what is left is hearing it say so. */
        val isIn: Boolean = false,
        val celebration: Celebration = Celebration.Small,
        val attempt: Int = 0,
    )

    sealed interface Action {
        /** The text of a code, from this screen's own camera only. */
        data class Scanned(val text: String) : Action
        data object NoCameraTapped : Action
        data object ScanInsteadTapped : Action
        data class Met(val meeting: KeyDoorClient.Meeting) : Action
        data class AnswerTyped(val text: String) : Action
        data class Proven(val keys: KeyDoorKeys) : Action
        data object Arrived : Action
        data class Refused(val problem: Problem) : Action
        data object RetryTapped : Action
        /** The moment is over: the parent closes this and reads its lists again. */
        data object Finished : Action
        data object Closed : Action
    }

    private data class CancelID(val server: String)

    companion object {
        /** The computer proven, its answer to this phone. */
        const val STEPS = 2
        const val ANSWER_LENGTH = 4
        private const val NAME_LENGTH = 60
        internal val phoneName: String get() = (Build.MODEL ?: "Android").take(NAME_LENGTH)
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        is Action.Scanned -> {
            val code = KeyDoor.scanned(action.text)
            when {
                state.step != Step.Scan -> Reduced(state)
                code == null -> failed(state, Problem.OtherCode)
                else -> Reduced(
                    state.copy(step = Step.Connecting(0)),
                    Effect.merge(play(Haptic.tap), ask(state) { Action.Proven(it.scan(state.server, code, phoneName)) }),
                )
            }
        }

        Action.NoCameraTapped -> if (state.step != Step.Scan) Reduced(state) else meet(state)

        Action.ScanInsteadTapped -> Reduced(state.copy(step = Step.Scan), Effect.cancel(CancelID(state.server.persistenceID)))

        is Action.Met ->
            if (state.step != Step.Meeting) Reduced(state)
            else Reduced(state.copy(step = Step.Digits(action.meeting.opening, action.meeting.digits)))

        is Action.AnswerTyped -> {
            val step = state.step as? Step.Digits
            if (step == null || action.text.length != ANSWER_LENGTH) {
                Reduced(state)
            } else {
                when (val typed = step.opening.typed(action.text)) {
                    is KeyDoor.Typed.Kept -> kept(state, typed.keys)
                    is KeyDoor.Typed.Wrong -> Reduced(state.copy(step = step.copy(left = typed.left)), play(Haptic.error))
                    KeyDoor.Typed.Over -> failed(state, Problem.WrongDigits)
                }
            }
        }

        is Action.Proven -> if (state.step !is Step.Connecting) Reduced(state) else kept(state, action.keys)

        Action.Arrived -> if (state.step !is Step.Connecting) Reduced(state) else Reduced(state.copy(step = Step.Connected))

        is Action.Refused -> failed(state, action.problem)

        Action.RetryTapped -> when {
            state.step !is Step.Failed -> Reduced(state)
            state.isIn && state.step.problem == Problem.Unreachable -> arrive(state.copy(attempt = state.attempt + 1))
            else -> Reduced(state.copy(step = Step.Scan, isIn = false, attempt = state.attempt + 1))
        }

        Action.Finished, Action.Closed -> Reduced(state)
    }

    private fun meet(state: State): Reduced<State, Action> = Reduced(
        state.copy(step = Step.Meeting),
        Effect.merge(play(Haptic.tap), ask(state) { Action.Met(it.meet(state.server, phoneName)) }),
    )

    /** The computer is proven: saved at once, before anything else can go wrong. */
    private fun kept(state: State, keys: KeyDoorKeys): Reduced<State, Action> {
        val saved = shared(ServerSharedKeys.keyDoor)
        val isFirst = saved.value?.computers.isNullOrEmpty()
        saved.set(keys)
        return arrive(state.copy(isIn = true, celebration = if (isFirst) Celebration.Big else Celebration.Small))
    }

    private fun arrive(state: State): Reduced<State, Action> = Reduced(
        state.copy(step = Step.Connecting(1)),
        ask(state) {
            it.arrive(state.server)
            Action.Arrived
        },
    )

    private fun failed(state: State, problem: Problem): Reduced<State, Action> =
        Reduced(state.copy(step = Step.Failed(problem)), play(Haptic.error))

    private fun ask(state: State, work: suspend (KeyDoorClient) -> Action): Effect<Action> = Effect.run<Action> { send ->
        val next = try {
            work(dependency(KeyDoorClient))
        } catch (error: KeyDoorError) {
            Action.Refused(error.reason.problem)
        } catch (error: OpenCodeClientError) {
            Action.Refused(if ((error.statusCode ?: 500) >= 500) Problem.Unreachable else Problem.Other)
        }
        send(next)
    }.cancellable(CancelID(state.server.persistenceID), cancelInFlight = true)

    private fun play(haptic: Haptic): Effect<Action> = Effect.run { _ -> dependency(HapticsClient).play(haptic) }

    private val KeyDoorError.Reason.problem: Problem
        get() = when (this) {
            KeyDoorError.Reason.Unsupported -> Problem.Unsupported
            KeyDoorError.Reason.Closed, KeyDoorError.Reason.NotLetIn -> Problem.Closed
            KeyDoorError.Reason.NotThatComputer -> Problem.NotThatComputer
            KeyDoorError.Reason.KeyGone, KeyDoorError.Reason.KeyFormat, KeyDoorError.Reason.KeyRefused -> Problem.Other
        }
}
