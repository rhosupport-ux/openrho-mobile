// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.lock.PhoneLock
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.core.strings.localized
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.friendlyName
import ai.opencode.server.terminals.Terminal
import ai.opencode.server.terminals.TerminalList
import ai.opencode.server.terminals.TerminalOpening
import ai.opencode.server.terminals.TerminalsClient
import java.time.Duration
import java.time.Instant
import kotlin.time.Duration.Companion.seconds

/** The person's own terminals on every saved computer, and the one that is open. */
class TerminalsFeature : Reducer<TerminalsFeature.State, TerminalsFeature.Action> {
    data class State(
        /** The computer in use first. */
        val computers: List<Computer> = emptyList(),
        val lock: Lock = Lock.Shut,
        /** Which tile is being opened, by [Tile.id]. */
        val opening: String? = null,
        val trouble: String? = null,
        val shell: Shell? = null,
        /** Opens as soon as its computer has listed it. */
        val wanted: Wanted? = null,
        val isOnScreen: Boolean = false,
        val isSceneActive: Boolean = true,
    ) {
        val isWatching: Boolean get() = isOnScreen && isSceneActive && lock == Lock.Open && shell == null

        /** Every terminal there is, in the order of the page: a swipe goes along it. */
        val tiles: List<Tile> get() = computers.flatMap { computer -> computer.terminals.map { Tile(computer.server, it) } }

        companion object {
            fun of(current: OpenCodeServer?, saved: List<OpenCodeServer>): State {
                val others = saved.filter { it.persistenceID != current?.persistenceID }.sortedBy { it.friendlyName.lowercase() }
                return State((listOfNotNull(current) + others).map(::Computer))
            }
        }
    }

    data class Computer(
        val server: OpenCodeServer,
        val reach: Reach = Reach.Waiting,
        val terminals: List<Terminal> = emptyList(),
        val hasTmux: Boolean = true,
    ) {
        val id: String get() = server.persistenceID
        val name: String get() = server.friendlyName
    }

    enum class Reach { Waiting, Here, Off, NotAllowed, Unsupported, SignInFailed }

    /** [NoLock]: the phone has no screen lock, and without one nobody gets in here. */
    enum class Lock { Shut, Asking, Open, NoLock }

    data class Tile(val server: OpenCodeServer, val terminal: Terminal) {
        val id: String get() = "${server.persistenceID} ${terminal.key}"
    }

    data class Shell(val server: OpenCodeServer, val terminal: Terminal) {
        val id: String get() = "${server.persistenceID} ${terminal.key}"
    }

    /** One terminal from outside this page: its computer's `persistenceID` and its [Terminal.key]. */
    data class Wanted(val computerID: String, val key: String)

    sealed interface Listing {
        data class Read(val list: TerminalList) : Listing
        data class Failed(val error: OpenCodeClientError) : Listing
    }

    sealed interface Action {
        data object Task : Action
        data object Disappeared : Action
        data class SceneChanged(val isActive: Boolean) : Action
        data object UnlockTapped : Action
        data class LockAnswered(val answer: PhoneLock.Answer) : Action
        data class Listed(val computerID: String, val listing: Listing) : Action
        data class TileTapped(val id: String) : Action
        data class NewTapped(val computerID: String) : Action
        /** From a notification or a Home Screen shortcut. */
        data class WantedFromOutside(val wanted: Wanted) : Action
        data class Opened(val server: OpenCodeServer, val terminal: Terminal) : Action
        data class OpenFailed(val error: OpenCodeClientError) : Action
        /** 1 is the next one, -1 the one before. */
        data class Swiped(val by: Int) : Action
        data object ShellClosed : Action
        data object TroubleSeen : Action
        data class AsksForLockChanged(val asks: Boolean) : Action
    }

    sealed interface CancelID {
        data object Watch : CancelID
        data object Open : CancelID
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        Action.Task -> enter(state.copy(isOnScreen = true))
        Action.Disappeared -> watch(state.copy(isOnScreen = false))
        is Action.SceneChanged -> if (action.isActive == state.isSceneActive) Reduced(state) else {
            val next = state.copy(isSceneActive = action.isActive)
            if (action.isActive && next.isOnScreen && next.lock == Lock.Open && !isFresh()) shut(next) else watch(next)
        }
        Action.UnlockTapped -> ask(state)
        is Action.LockAnswered -> when (action.answer) {
            PhoneLock.Answer.Opened -> {
                shared(TerminalsSharedKeys.openedAt).set(dependency(DateClient).now().toEpochMilli())
                watch(state.copy(lock = Lock.Open))
            }
            PhoneLock.Answer.StayedShut -> Reduced(state.copy(lock = Lock.Shut))
            PhoneLock.Answer.NoLock -> Reduced(state.copy(lock = Lock.NoLock))
        }
        is Action.Listed -> found(
            state.copy(computers = state.computers.map { if (it.id == action.computerID) it.heard(action.listing) else it }),
            action.computerID,
        )
        is Action.WantedFromOutside -> when {
            state.shell?.let { Wanted(it.server.persistenceID, it.terminal.key) } == action.wanted -> Reduced(state)
            state.computers.none { it.id == action.wanted.computerID } -> watch(state.copy(shell = null, trouble = localized(R.string.terminals_gone)))
            else -> watch(state.copy(shell = null, opening = null, trouble = null, wanted = action.wanted))
        }
        is Action.TileTapped -> state.tiles.firstOrNull { it.id == action.id }?.let { open(state.copy(wanted = null), it.server, it.terminal) } ?: Reduced(state)
        is Action.NewTapped -> state.computers.firstOrNull { it.id == action.computerID }?.let { open(state.copy(wanted = null), it.server, null) } ?: Reduced(state)
        is Action.Opened -> if (state.opening == null) Reduced(state) else {
            watch(state.copy(opening = null, shell = Shell(action.server, action.terminal)))
        }
        is Action.OpenFailed -> Reduced(state.copy(opening = null, trouble = words(action.error)))
        is Action.Swiped -> {
            val tiles = state.tiles
            val here = tiles.indexOfFirst { it.id == state.shell?.id }
            if (here < 0 || tiles.size < 2) Reduced(state) else {
                val next = tiles[Math.floorMod(here + action.by, tiles.size)]
                open(state, next.server, next.terminal)
            }
        }
        Action.ShellClosed -> watch(state.copy(shell = null, opening = null))
        Action.TroubleSeen -> Reduced(state.copy(trouble = null))
        // Only from the open page, so whoever turns it off has passed the lock.
        is Action.AsksForLockChanged -> {
            if (state.lock == Lock.Open) shared(TerminalsSharedKeys.asksForLock).set(action.asks)
            Reduced(state)
        }
    }

    private fun enter(state: State): Reduced<State, Action> = when {
        state.lock == Lock.Open -> watch(state)
        isFresh() -> watch(state.copy(lock = Lock.Open))
        state.lock == Lock.Asking -> Reduced(state)
        else -> ask(state)
    }

    private fun isFresh(): Boolean {
        if (!shared(TerminalsSharedKeys.asksForLock).value) return true
        val opened = shared(TerminalsSharedKeys.openedAt).value ?: return false
        val since = Duration.between(Instant.ofEpochMilli(opened), dependency(DateClient).now())
        return !since.isNegative && since < STAYS_OPEN
    }

    private fun ask(state: State): Reduced<State, Action> = Reduced(
        state.copy(lock = Lock.Asking),
        Effect.run { send ->
            val answer = dependency(PhoneLock).open(localized(R.string.terminals_lock_title), localized(R.string.terminals_lock_sentence))
            send(Action.LockAnswered(answer))
        },
    )

    private fun shut(state: State): Reduced<State, Action> {
        val asked = ask(state.copy(lock = Lock.Shut, shell = null, opening = null))
        return Reduced(asked.state, Effect.merge(Effect.cancel(CancelID.Watch), Effect.cancel(CancelID.Open), asked.effect))
    }

    /** Asks each computer by itself, so a sleeping one holds up nobody. */
    private fun watch(state: State): Reduced<State, Action> {
        if (!state.isWatching) return Reduced(state, Effect.cancel(CancelID.Watch))
        val client = dependency(TerminalsClient)
        val clock = dependency(Clock)
        val asks = state.computers.map { computer ->
            Effect.run<Action> { send ->
                while (true) {
                    val listing = try {
                        Listing.Read(client.list(computer.server))
                    } catch (error: OpenCodeClientError) {
                        Listing.Failed(error)
                    }
                    send(Action.Listed(computer.id, listing))
                    clock.sleep(LOOK_AGAIN)
                }
            }
        }
        return Reduced(state, Effect.merge(asks).cancellable(CancelID.Watch, cancelInFlight = true))
    }

    /** The wanted one, once [computerID] has answered. */
    private fun found(state: State, computerID: String): Reduced<State, Action> {
        val wanted = state.wanted?.takeIf { it.computerID == computerID } ?: return Reduced(state)
        val computer = state.computers.first { it.id == computerID }
        val next = state.copy(wanted = null)
        val terminal = computer.terminals.firstOrNull { it.key == wanted.key }
        return when {
            // Its own words stand under its name.
            computer.reach != Reach.Here -> Reduced(next)
            terminal == null -> Reduced(next.copy(trouble = localized(R.string.terminals_gone)))
            else -> open(next, computer.server, terminal)
        }
    }

    /** Null opens the person's own shell. */
    private fun open(state: State, server: OpenCodeServer, terminal: Terminal?): Reduced<State, Action> {
        if (state.lock != Lock.Open) return Reduced(state)
        val id = terminal?.let { Tile(server, it).id } ?: server.persistenceID
        if (state.opening == id) return Reduced(state)
        val opening = when {
            terminal == null -> TerminalOpening()
            terminal.name != null -> TerminalOpening(name = terminal.name)
            else -> terminal.tmux?.let { TerminalOpening(tmux = TerminalOpening.TmuxRef(it.session, it.index.toString())) }
        }
        val next = state.copy(opening = id, trouble = null)
        // One that is open and has neither a name nor a window is taken as it stands.
        if (opening == null || terminal?.id != null) {
            return if (terminal?.id == null) Reduced(state) else watch(next.copy(opening = null, shell = Shell(server, terminal)))
        }
        return Reduced(
            next,
            Effect.run<Action> { send ->
                try {
                    send(Action.Opened(server, dependency(TerminalsClient).open(server, opening)))
                } catch (error: OpenCodeClientError) {
                    send(Action.OpenFailed(error))
                }
            }.cancellable(CancelID.Open, cancelInFlight = true),
        )
    }

    private fun Computer.heard(listing: Listing): Computer = when (listing) {
        is Listing.Read -> copy(reach = Reach.Here, terminals = listing.list.terminals, hasTmux = listing.list.tmux != "missing")
        is Listing.Failed -> {
            val error = listing.error
            when {
                error.statusCode == 401 -> copy(reach = Reach.SignInFailed, terminals = emptyList())
                error.statusCode == 403 -> copy(reach = Reach.NotAllowed, terminals = emptyList())
                error.statusCode == 404 -> copy(reach = Reach.Unsupported, terminals = emptyList())
                // One lost answer is not a computer that went away: its tiles stay to read.
                else -> copy(reach = Reach.Off)
            }
        }
    }

    private fun words(error: OpenCodeClientError): String = when (error.refusal) {
        "tmux_missing" -> localized(R.string.terminals_tmux_missing)
        "terminal_gone", "terminal_ended" -> localized(R.string.terminals_gone)
        "folder_missing" -> localized(R.string.terminals_folder_missing)
        "terminals_off" -> localized(R.string.terminals_not_allowed)
        else -> if ((error.statusCode ?: 0) >= 500) localized(R.string.terminals_not_opened) else error.message
    }

    private companion object {
        val STAYS_OPEN: Duration = Duration.ofHours(1)
        val LOOK_AGAIN = 3.seconds
    }
}
