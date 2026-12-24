package ai.opencode.feature.settings.atworknow

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.connection.localizedStandardCompare
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.friendlyName
import ai.opencode.server.model.OpenCodeAtWorkInfo
import ai.opencode.server.model.OpenCodeServerHealth
import ai.opencode.server.model.OpenCodeSession
import java.time.Duration
import java.time.Instant
import kotlin.math.roundToInt
import kotlin.time.Duration.Companion.seconds

/**
 * Settings › At Work Now: every saved computer, how it is doing, and the sessions its agents are
 * running right now. Each computer is asked on its own, every five seconds while the page is up,
 * and nothing here changes which computer the app uses.
 */
class AtWorkNowFeature : Reducer<AtWorkNowFeature.State, AtWorkNowFeature.Action> {
    data class State(
        /** The computer in use, first in [computers]. */
        val current: OpenCodeServer? = null,
        val computers: List<Computer> = emptyList(),
        /** Nothing has answered yet: the page shows the app's loading look. */
        val isLoading: Boolean = false,
        val isOnScreen: Boolean = false,
        val isSceneActive: Boolean = true,
        val isLoopRunning: Boolean = false,
        /** A session the person tapped, for the view to open and then clear. */
        val openRequest: OpenRequest? = null,
    ) {
        val isWatching: Boolean get() = isOnScreen && isSceneActive

        companion object {
            /** The computer in use first, then the others by the name a person sees. */
            fun of(current: OpenCodeServer?, saved: List<OpenCodeServer>): State {
                val ordered = ordered(current, saved)
                return State(
                    current = current,
                    computers = ordered.map { Computer(it, isCurrent = it.persistenceID == current?.persistenceID) },
                    isLoading = ordered.isNotEmpty(),
                )
            }

            fun ordered(current: OpenCodeServer?, saved: List<OpenCodeServer>): List<OpenCodeServer> {
                val others = saved
                    .filter { it.persistenceID != current?.persistenceID }
                    .sortedWith { a, b -> localizedStandardCompare(a.friendlyName, b.friendlyName) }
                return if (current == null) others else listOf(current) + others
            }
        }
    }

    data class Computer(
        val server: OpenCodeServer,
        val isCurrent: Boolean,
        val reach: Reach = Reach.Waiting,
        val health: OpenCodeServerHealth? = null,
        /** What was read of each session: kept, so a title is read once. */
        val sessions: Map<String, SessionRead> = emptyMap(),
        val activeIDs: Set<String> = emptySet(),
        val sessionsAtWork: List<Session> = emptyList(),
        val lastSeen: Instant? = null,
        val lastAskedAt: Instant? = null,
        val lastAskFailed: Boolean = false,
        val isAsking: Boolean = false,
        /** Sessions whose read is on its way: each is read once. */
        val reading: Set<String> = emptySet(),
    ) {
        val id: String get() = server.persistenceID
        val name: String get() = server.friendlyName
    }

    /** What a computer is doing, in words. */
    enum class Reach { Waiting, AtWork, Quiet, Off, SignInFailed }

    data class SessionRead(val title: String?, val directory: String?, val parentID: String?) {
        val folderName: String? get() = directory?.trimEnd('/')?.substringAfterLast('/')?.ifEmpty { null }

        companion object {
            fun of(session: OpenCodeSession) = SessionRead(
                title = session.title.takeIf { it.isNotBlank() },
                directory = session.directory.takeIf { it.isNotBlank() },
                parentID = session.parentID,
            )
        }
    }

    /** One top session at work, and how many of its helpers run under it. */
    data class Session(val id: String, val title: String?, val folder: String?, val helpers: Int)

    data class OpenRequest(val server: OpenCodeServer, val sessionID: String)

    sealed interface AskResult {
        data class Answered(val info: OpenCodeAtWorkInfo, val activeIDs: Set<String>) : AskResult
        data class Failed(val error: OpenCodeClientError) : AskResult
    }

    sealed interface SessionReadResult {
        data class Read(val read: SessionRead) : SessionReadResult
        data class Failed(val error: OpenCodeClientError) : SessionReadResult
    }

    sealed interface Action {
        data object Task : Action
        data object Disappeared : Action
        data class SceneChanged(val active: Boolean) : Action
        data object Tick : Action
        data class AskAgain(val serverID: String) : Action
        data class Asked(val serverID: String, val result: AskResult) : Action
        data class SessionRead(val serverID: String, val sessionID: String, val result: SessionReadResult) : Action
        data class SessionTapped(val serverID: String, val sessionID: String) : Action
        data object OpenHandled : Action
        data object Closed : Action
    }

    sealed interface CancelID {
        data object Loop : CancelID
        data class Ask(val serverID: String) : CancelID
        data class AskAgain(val serverID: String) : CancelID
        data class Read(val serverID: String, val sessionID: String) : CancelID
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        Action.Task -> start(state.copy(isOnScreen = true))
        Action.Disappeared -> stop(state.copy(isOnScreen = false))
        is Action.SceneChanged -> {
            val next = state.copy(isSceneActive = action.active)
            if (next.isWatching) start(next) else stop(next)
        }
        Action.Tick -> if (state.isWatching) askAll(state) else Reduced(state)
        is Action.AskAgain -> {
            val index = state.computers.indexOfFirst { it.id == action.serverID }
            if (!state.isWatching || index < 0 || state.computers[index].isAsking) {
                Reduced(state)
            } else {
                ask(state, index)
            }
        }
        is Action.Asked -> asked(state, action)
        is Action.SessionRead -> sessionRead(state, action)
        is Action.SessionTapped -> {
            val computer = state.computers.firstOrNull { it.id == action.serverID }
            if (computer == null) Reduced(state) else Reduced(state.copy(openRequest = OpenRequest(computer.server, action.sessionID)))
        }
        Action.OpenHandled -> Reduced(state.copy(openRequest = null))
        Action.Closed -> stop(state.copy(openRequest = null))
    }

    /** Every ask and read this page started, so the parent can end them when it drops the page. */
    fun cancelAll(state: State): Effect<Action> = Effect.merge(
        listOf<Effect<Action>>(Effect.cancel(CancelID.Loop)) +
            state.computers.flatMap { computer ->
                listOf<Effect<Action>>(
                    Effect.cancel(CancelID.Ask(computer.id)),
                    Effect.cancel(CancelID.AskAgain(computer.id)),
                ) + computer.reading.map { Effect.cancel(CancelID.Read(computer.id, it)) }
            },
    )

    private fun start(state: State): Reduced<State, Action> {
        if (!state.isWatching) return Reduced(state)
        val asks = askAll(state)
        if (asks.state.isLoopRunning) return asks
        return Reduced(asks.state.copy(isLoopRunning = true), Effect.merge(asks.effect, loop()))
    }

    private fun loop(): Effect<Action> = Effect.run<Action> { send ->
        val clock = dependency(Clock)
        while (true) {
            clock.sleep(POLL_INTERVAL)
            send(Action.Tick)
        }
    }.cancellable(CancelID.Loop)

    private fun stop(state: State): Reduced<State, Action> {
        val effects = mutableListOf<Effect<Action>>(Effect.cancel(CancelID.Loop))
        val computers = state.computers.map { computer ->
            computer.reading.forEach { effects += Effect.cancel(CancelID.Read(computer.id, it)) }
            effects += Effect.cancel(CancelID.Ask(computer.id))
            effects += Effect.cancel(CancelID.AskAgain(computer.id))
            computer.copy(isAsking = false, reading = emptySet())
        }
        return Reduced(state.copy(isLoopRunning = false, computers = computers), Effect.merge(effects))
    }

    private fun askAll(state: State): Reduced<State, Action> {
        var next = state
        val effects = mutableListOf<Effect<Action>>()
        state.computers.indices.forEach { index ->
            if (!next.computers[index].isAsking) {
                val asked = ask(next, index)
                next = asked.state
                effects += asked.effect
            }
        }
        return Reduced(next, Effect.merge(effects))
    }

    private fun ask(state: State, index: Int): Reduced<State, Action> {
        val computer = state.computers[index]
        val client = dependency(OpenCodeClient)
        val next = state.copy(
            computers = state.computers.toMutableList().also { it[index] = computer.copy(isAsking = true) },
        )
        val effect = Effect.run<Action> { send ->
            try {
                val info = client.atWorkInfo(computer.server)
                val active = client.activeSessionIDs(info.server)
                send(Action.Asked(computer.id, AskResult.Answered(info, active)))
            } catch (error: OpenCodeClientError) {
                send(Action.Asked(computer.id, AskResult.Failed(error)))
            }
        }.cancellable(CancelID.Ask(computer.id), cancelInFlight = true)
        return Reduced(next, effect)
    }

    private fun asked(state: State, action: Action.Asked): Reduced<State, Action> {
        val index = state.computers.indexOfFirst { it.id == action.serverID }
        if (index < 0 || !state.computers[index].isAsking) return Reduced(state)
        val now = dependency(DateClient).now()
        var computer = state.computers[index].copy(isAsking = false, lastAskedAt = now)
        val computers = state.computers.toMutableList()
        return when (val result = action.result) {
            is AskResult.Answered -> {
                computer = computer.copy(
                    server = result.info.server,
                    health = result.info.health,
                    activeIDs = result.activeIDs,
                    reach = if (result.activeIDs.isEmpty()) Reach.Quiet else Reach.AtWork,
                    lastSeen = now,
                    lastAskFailed = false,
                )
                computers[index] = computer
                val withChats = rebuildChats(state.copy(computers = computers, isLoading = false), index)
                val reads = readMissing(withChats, index)
                val again = askAgainIfBusyMissing(reads.state, index)
                Reduced(reads.state, Effect.merge(reads.effect, again))
            }
            is AskResult.Failed -> {
                computer = computer.copy(
                    lastAskFailed = true,
                    reach = if (result.error.statusCode == 401) Reach.SignInFailed else Reach.Off,
                )
                computers[index] = computer
                Reduced(state.copy(computers = computers, isLoading = false))
            }
        }
    }

    /**
     * A health answer without `cpu.busy` comes from a computer still warming up: ask this one again
     * shortly, and show no percent until it answers.
     */
    private fun askAgainIfBusyMissing(state: State, index: Int): Effect<Action> {
        val computer = state.computers[index]
        val cpu = computer.health?.cpu
        if (cpu == null || cpu.busy != null) return Effect.cancel(CancelID.AskAgain(computer.id))
        return Effect.run<Action> { send ->
            dependency(Clock).sleep(BUSY_RETRY_DELAY)
            send(Action.AskAgain(computer.id))
        }.cancellable(CancelID.AskAgain(computer.id), cancelInFlight = true)
    }

    /** Reads every session the page hasn't read yet: the active ones, and each parent above them. */
    private fun readMissing(state: State, index: Int): Reduced<State, Action> {
        val computer = state.computers[index]
        val needed = LinkedHashSet<String>()
        for (id in computer.activeIDs.sorted()) {
            var current = id
            var hops = 0
            while (hops < MAX_PARENT_HOPS) {
                val read = computer.sessions[current]
                if (read == null) {
                    needed += current
                    break
                }
                val parent = read.parentID ?: break
                if (computer.sessions[parent] == null) {
                    needed += parent
                    break
                }
                current = parent
                hops++
            }
        }
        needed.removeAll(computer.reading)
        if (needed.isEmpty()) return Reduced(state)
        val client = dependency(OpenCodeClient)
        val effects = needed.map { sessionID ->
            Effect.run<Action> { send ->
                try {
                    val session = client.atWorkSession(computer.server, sessionID)
                    send(Action.SessionRead(computer.id, sessionID, SessionReadResult.Read(SessionRead.of(session))))
                } catch (error: OpenCodeClientError) {
                    send(Action.SessionRead(computer.id, sessionID, SessionReadResult.Failed(error)))
                }
            }.cancellable(CancelID.Read(computer.id, sessionID), cancelInFlight = true)
        }
        val next = state.copy(
            computers = state.computers.toMutableList().also {
                it[index] = computer.copy(reading = computer.reading + needed)
            },
        )
        return Reduced(next, Effect.merge(effects))
    }

    private fun sessionRead(state: State, action: Action.SessionRead): Reduced<State, Action> {
        val index = state.computers.indexOfFirst { it.id == action.serverID }
        if (index < 0) return Reduced(state)
        val computer = state.computers[index]
        val updated = when (val result = action.result) {
            is SessionReadResult.Read -> computer.copy(sessions = computer.sessions + (action.sessionID to result.read))
            is SessionReadResult.Failed -> computer
        }.copy(reading = computer.reading - action.sessionID)
        val next = rebuildChats(
            state.copy(computers = state.computers.toMutableList().also { it[index] = updated }),
            index,
        )
        // A chat that can't be read waits for the next five-second ask: asking again from here would never stop.
        if (!next.isWatching || action.result is SessionReadResult.Failed) return Reduced(next)
        return readMissing(next, index)
    }

    private fun rebuildChats(state: State, index: Int): State {
        val computer = state.computers[index]
        val groups = LinkedHashMap<String, Session>()
        for (id in computer.activeIDs) {
            val top = topSession(id, computer.sessions)
            val read = computer.sessions[top]
            val existing = groups[top] ?: Session(top, read?.title, read?.folderName, 0)
            groups[top] = if (id == top) existing else existing.copy(helpers = existing.helpers + 1)
        }
        val sessions = groups.values.sortedWith { a, b ->
            val byTitle = a.title.orEmpty().lowercase().compareTo(b.title.orEmpty().lowercase())
            if (byTitle != 0) byTitle else a.id.compareTo(b.id)
        }
        return state.copy(computers = state.computers.toMutableList().also { it[index] = computer.copy(sessionsAtWork = sessions) })
    }

    private fun topSession(id: String, sessions: Map<String, SessionRead>): String {
        var current = id
        val seen = hashSetOf(id)
        var hops = 0
        while (hops < MAX_PARENT_HOPS) {
            val parent = sessions[current]?.parentID ?: break
            if (!seen.add(parent)) break
            current = parent
            hops++
        }
        return current
    }

    companion object {
        /** How often every computer is asked while the page is up. */
        val POLL_INTERVAL = 5.seconds

        /** A health answer without `cpu.busy` is asked again after this. */
        val BUSY_RETRY_DELAY = 2.seconds

        /** How far a helper's chain is followed to find its top session. */
        const val MAX_PARENT_HOPS = 8

        fun percentWords(busy: Double): String =
            localized(R.string.settings_at_work_now_percent_busy, (minOf(1.0, maxOf(0.0, busy)) * 100).roundToInt())

        /** The words for a memory or disk reading, and whether it is under a tenth free. */
        fun spaceWords(space: OpenCodeServerHealth.Space?, memory: Boolean = false): Pair<String, Boolean> {
            val reading = space ?: return localized(R.string.settings_at_work_now_not_known) to false
            val free = reading.free ?: return localized(R.string.settings_at_work_now_not_known) to false
            val freeText = bytes(free, memory)
            val total = reading.total ?: return localized(R.string.settings_at_work_now_free, freeText) to false
            if (total <= 0) return localized(R.string.settings_at_work_now_free, freeText) to false
            return localized(R.string.settings_at_work_now_free_of, freeText, bytes(total, memory)) to (free.toDouble() / total < 0.1)
        }

        fun freeFraction(space: OpenCodeServerHealth.Space?): Double? {
            val free = space?.free ?: return null
            val total = space.total ?: return null
            if (total <= 0) return null
            return (free.toDouble() / total).coerceIn(0.0, 1.0)
        }

        /** Memory is sold in 1024s and disks in 1000s: a 64 GB computer says 64 GB. */
        fun bytes(count: Long, memory: Boolean = false): String {
            val format = java.text.DecimalFormat("0.#", java.text.DecimalFormatSymbols(java.util.Locale.US))
            return localized(R.string.settings_at_work_now_gigabytes, format.format(count / if (memory) 1_073_741_824.0 else 1_000_000_000.0))
        }

        /** A computer that answered without `health`: it predates the field. */
        fun showsUpdateLine(computer: Computer): Boolean =
            computer.health == null && computer.reach != Reach.Waiting && !computer.lastAskFailed

        /** "2 min ago", for the greyed line under what was last seen. */
        fun relativeWords(since: Instant, now: Instant): String {
            val seconds = maxOf(0, Duration.between(since, now).seconds)
            return when {
                seconds < 60 -> localized(R.string.settings_at_work_now_just_now)
                seconds < 3_600 -> localized(R.string.settings_at_work_now_minutes_ago, (seconds / 60).toInt())
                seconds < 86_400 -> localized(R.string.settings_at_work_now_hours_ago, (seconds / 3_600).toInt())
                else -> localized(R.string.settings_at_work_now_days_ago, (seconds / 86_400).toInt())
            }
        }
    }
}
