package ai.opencode.feature.terminals

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.lock.PhoneLock
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.terminals.TerminalsFeature.Action
import ai.opencode.feature.terminals.TerminalsFeature.Lock
import ai.opencode.feature.terminals.TerminalsFeature.Reach
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.terminals.Terminal
import ai.opencode.server.terminals.TerminalList
import ai.opencode.server.terminals.TerminalOpening
import ai.opencode.server.terminals.TerminalsClient
import java.time.Instant
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class TerminalsFeatureTests {
    @get:Rule val isolation = TestIsolationRule()

    private val studio = OpenCodeServer(url = "http://10.0.0.4:4096", username = "opencode", password = "a", name = "Studio")
    private val laptop = OpenCodeServer(url = "http://10.0.0.5:4096", username = "opencode", password = "b", name = "Laptop")
    private val named = Terminal(key = "tmux:a", name = "claude-a", tmux = Terminal.TmuxWindow("claude-a", "main", 0))
    private val window = Terminal(key = "tmux:b", tmux = Terminal.TmuxWindow("work", "logs", 2))
    private val running = Terminal(key = "pty:c", id = "pty_c", title = "zsh")

    private var now = Instant.ofEpochSecond(1_800_000_000)
    private var asked = 0
    private var answer = PhoneLock.Answer.Opened
    private val opened = mutableListOf<TerminalOpening>()
    private var lists: (OpenCodeServer) -> TerminalList = { TerminalList("ready", listOf(named, window, running)) }

    private fun TestScope.store(vararg saved: OpenCodeServer, clock: TestClock = TestClock()) =
        TestStore(TerminalsFeature.State.of(studio, listOf(studio) + saved), TerminalsFeature(), this) {
            this[Clock] = clock
            this[DateClient] = DateClient { now }
            this[PhoneLock] = PhoneLock { _, _ -> asked += 1; answer }
            this[TerminalsClient] = TerminalsClient(
                list = { lists(it) },
                open = { _, opening ->
                    opened += opening
                    if (opening.tmux != null) throw OpenCodeClientError("", statusCode = 409, refusal = "tmux_missing")
                    named.copy(id = "pty_a")
                },
                stream = { _, _, _, _ -> emptyFlow() },
                type = { _, _, _, _, _, _ -> },
                resize = { _, _, _, _ -> },
                stop = { _, _, _ -> },
            )
        }.also { it.exhaustive = false }

    private fun id(server: OpenCodeServer, terminal: Terminal) = TerminalsFeature.Tile(server, terminal).id

    @Test fun nothingIsAskedOfAComputerBeforeThePhoneIsUnlocked() = runTest {
        var reads = 0
        lists = { reads += 1; TerminalList() }
        answer = PhoneLock.Answer.StayedShut
        val store = store()
        store.send(Action.Task)
        store.receive(matches = { it is Action.LockAnswered })
        assertEquals(Lock.Shut, store.state.lock)
        assertEquals(0, reads)
        answer = PhoneLock.Answer.NoLock
        store.send(Action.UnlockTapped)
        store.receive(matches = { it is Action.LockAnswered })
        assertEquals(Lock.NoLock, store.state.lock)
        assertEquals(0, reads)
        store.finish()
    }

    @Test fun theLockIsAskedOnceAnHour() = runTest {
        val store = store()
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        store.send(Action.SceneChanged(false))
        now = now.plusSeconds(3_500)
        store.send(Action.SceneChanged(true))
        assertEquals(1, asked)
        store.send(Action.TileTapped(id(studio, running)))
        store.send(Action.SceneChanged(false))
        now = now.plusSeconds(200)
        store.send(Action.SceneChanged(true))
        store.receive(matches = { it is Action.LockAnswered })
        assertEquals(2, asked)
        // The open shell is not shown behind the question.
        assertNull(store.state.shell)
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun eachComputerSaysWhyItShowsNothing() = runTest {
        val answers = mapOf(401 to Reach.SignInFailed, 403 to Reach.NotAllowed, 404 to Reach.Unsupported, 500 to Reach.Off)
        for ((status, reach) in answers) {
            lists = { if (it == laptop) throw OpenCodeClientError("", statusCode = status) else TerminalList("ready", listOf(named)) }
            val store = store(laptop)
            store.send(Action.Task)
            store.receive(matches = { it is Action.Listed && it.computerID == laptop.persistenceID })
            assertEquals(reach, store.state.computers.last().reach)
            store.send(Action.Disappeared)
            store.finish()
        }
    }

    @Test fun theQuestionCanBeTurnedOffByWhoPassedIt() = runTest {
        answer = PhoneLock.Answer.StayedShut
        val shut = store()
        shut.send(Action.Task)
        shut.receive(matches = { it is Action.LockAnswered })
        shut.send(Action.AsksForLockChanged(false))
        assertTrue(shared(TerminalsSharedKeys.asksForLock).value)
        shut.finish()

        answer = PhoneLock.Answer.Opened
        val store = store()
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        store.send(Action.AsksForLockChanged(false))
        assertFalse(shared(TerminalsSharedKeys.asksForLock).value)
        store.send(Action.SceneChanged(false))
        now = now.plusSeconds(7_200)
        store.send(Action.SceneChanged(true))
        assertEquals(2, asked)
        assertEquals(Lock.Open, store.state.lock)
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun tilesStayWhenOneAnswerIsLost() = runTest {
        val clock = TestClock()
        val store = store(clock = clock)
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        lists = { throw OpenCodeClientError("", statusCode = 503) }
        clock.advance(3.seconds)
        store.receive(matches = { it is Action.Listed })
        assertEquals(Reach.Off to 3, store.state.computers.single().let { it.reach to it.terminals.size })
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun aTapOpensByNameElseByWindowElseAsItStands() = runTest {
        val store = store()
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        store.send(Action.TileTapped(id(studio, named)))
        store.receive(matches = { it is Action.Opened })
        assertEquals("pty_a", store.state.shell?.terminal?.id)
        store.send(Action.ShellClosed)
        store.send(Action.TileTapped(id(studio, window)))
        store.receive(matches = { it is Action.OpenFailed })
        assertEquals(null, store.state.shell)
        assertEquals("tmux isn’t installed on this computer, so this one can’t open.", store.state.trouble)
        store.send(Action.TileTapped(id(studio, running)))
        assertEquals("pty_c", store.state.shell?.terminal?.id)
        assertEquals(listOf(TerminalOpening(name = "claude-a"), TerminalOpening(tmux = TerminalOpening.TmuxRef("work", "2"))), opened)
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun oneFromANotificationOpensAsSoonAsItsComputerHasListedIt() = runTest {
        answer = PhoneLock.Answer.StayedShut
        val store = store(laptop)
        store.send(Action.WantedFromOutside(TerminalsFeature.Wanted(laptop.persistenceID, "tmux:a")))
        store.send(Action.Task)
        store.receive(matches = { it is Action.LockAnswered })
        // Never past the lock.
        assertNull(store.state.shell)
        assertTrue(opened.isEmpty())

        answer = PhoneLock.Answer.Opened
        store.send(Action.UnlockTapped)
        store.receive(matches = { it is Action.Opened })
        assertEquals("${laptop.persistenceID} tmux:a", store.state.shell?.id)
        assertNull(store.state.wanted)
        assertEquals(1, opened.size)
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun oneThatIsGoneSaysSo() = runTest {
        val store = store()
        store.send(Action.WantedFromOutside(TerminalsFeature.Wanted(studio.persistenceID, "tmux:old")))
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        assertEquals("This terminal is gone.", store.state.trouble)
        assertNull(store.state.shell)
        store.send(Action.TroubleSeen)
        store.send(Action.WantedFromOutside(TerminalsFeature.Wanted("a computer taken away", "tmux:a")))
        assertEquals("This terminal is gone.", store.state.trouble)
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun aSwipeGoesRoundAllOfThem() = runTest {
        lists = { TerminalList("ready", listOf(running, running.copy(key = "pty:d", id = "pty_d"))) }
        val store = store()
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        store.send(Action.TileTapped(id(studio, running)))
        store.send(Action.Swiped(1))
        assertEquals("pty_d", store.state.shell?.terminal?.id)
        store.send(Action.Swiped(1))
        assertEquals("pty_c", store.state.shell?.terminal?.id)
        store.send(Action.Swiped(-1))
        assertEquals("pty_d", store.state.shell?.terminal?.id)
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun aNewMachineWaitsForAYesToItsFingerprintAndThenForItsKey() = runTest {
        var reads = 0
        var says: () -> TerminalList = { throw OpenCodeClientError("SHA256:one", 403, refusal = SshTerminals.NEW_SERVER) }
        lists = { if (it.isOwnMachine) { reads += 1; says() } else TerminalList() }
        val machine = OwnMachine.of("Shop", "shop", "me")!!
        val clock = TestClock()
        val store = store(clock = clock)
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        store.send(Action.MachineAdded(machine))
        store.receive(matches = { it is Action.Listed && it.computerID == machine.id })
        assertEquals(Reach.NewServer, store.state.computers.last().reach)
        assertEquals("SHA256:one", store.state.computers.last().detail)
        // Whoever keeps failing at the door is shut out by many a server.
        clock.advance(30.seconds)
        assertEquals(1, reads)
        store.send(Action.MachineTrusted(machine.id, "SHA256:other"))
        assertNull(shared(TerminalsSharedKeys.ownMachines).value.single().trusted)
        says = { throw OpenCodeClientError("ecdsa-sha2-nistp256 AAAA openrho-phone", 403, refusal = SshTerminals.KEY_NOT_THERE) }
        store.send(Action.MachineTrusted(machine.id, "SHA256:one"))
        assertEquals("SHA256:one", shared(TerminalsSharedKeys.ownMachines).value.single().trusted)
        store.receive(matches = { it is Action.Listed && it.computerID == machine.id })
        assertEquals(Reach.KeyNotThere, store.state.computers.last().reach)
        says = { TerminalList("ready", listOf(window)) }
        store.send(Action.AskAgainTapped(machine.id))
        store.receive(matches = { it is Action.Listed && it.computerID == machine.id })
        assertEquals(Reach.Here, store.state.computers.last().reach)
        store.send(Action.MachineRemoved(machine.id))
        assertTrue(shared(TerminalsSharedKeys.ownMachines).value.isEmpty())
        assertEquals(1, store.state.computers.size)
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun thereIsNoWayPastAChangedMachine() = runTest {
        val machine = OwnMachine.of("Shop", "shop", "me")!!.copy(trusted = "SHA256:one")
        val given = { shared(TerminalsSharedKeys.givenKeys).value }
        lists = { if (it.isOwnMachine) throw OpenCodeClientError("SHA256:two", 403, refusal = SshTerminals.CHANGED_SERVER) else TerminalList() }
        val store = store()
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        store.send(Action.MachineAdded(machine, BroughtKey("a key")))
        assertEquals(mapOf(machine.id to "a key"), given())
        store.receive(matches = { it is Action.Listed && it.computerID == machine.id })
        assertEquals(Reach.ChangedServer, store.state.computers.last().reach)
        store.send(Action.MachineTrusted(machine.id, "SHA256:two"))
        assertEquals("SHA256:one", shared(TerminalsSharedKeys.ownMachines).value.single().trusted)
        store.send(Action.MachineRemoved(machine.id))
        assertTrue("the key goes with its computer", given().isEmpty())
        store.send(Action.Disappeared)
        store.finish()
    }
}
