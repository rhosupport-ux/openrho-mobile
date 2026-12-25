package ai.opencode.feature.terminals

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.lock.PhoneLock
import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.TestStore
import ai.opencode.core.strings.localized
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.terminals.TerminalsFeature.Action
import ai.opencode.feature.terminals.TerminalsFeature.Lock
import ai.opencode.feature.terminals.TerminalsFeature.Reach
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.rhobear.RhobearAccount
import ai.opencode.server.rhobear.RhobearAccountClient
import ai.opencode.server.terminals.Terminal
import ai.opencode.server.terminals.TerminalList
import ai.opencode.server.terminals.TerminalOpening
import ai.opencode.server.terminals.TerminalsClient
import java.time.Instant
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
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

    private fun TestScope.store(vararg saved: OpenCodeServer, clock: TestClock = TestClock(), cloud: Cloud = Cloud("[]")) =
        TestStore(TerminalsFeature.State.of(studio, listOf(studio) + saved), TerminalsFeature(), this) {
            this[Clock] = clock
            this[RhobearAccountClient] = RhobearAccountClient(http = { OkHttpClient.Builder().addInterceptor(cloud).build() }, io = Dispatchers.Unconfined, phoneName = "Phone")
            this[DateClient] = DateClient { now }
            this[PhoneLock] = PhoneLock { _, _ -> asked += 1; answer }
            val client = TerminalsClient(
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
            this[TerminalsClient] = client
            this[SshTerminals] = client
        }.also { it.exhaustive = false }

    /** As the store sees it: every test store keeps its own shared values. */
    private fun <T> TestStore<TerminalsFeature.State, Action>.value(key: SharedKey<T>): T = withDependencies { shared(key).value }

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
        assertTrue(shut.value(TerminalsSharedKeys.asksForLock))
        shut.finish()

        answer = PhoneLock.Answer.Opened
        val store = store()
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        store.send(Action.AsksForLockChanged(false))
        assertFalse(store.value(TerminalsSharedKeys.asksForLock))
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
        assertNull(store.value(TerminalsSharedKeys.ownMachines).single().trusted)
        says = { throw OpenCodeClientError("ecdsa-sha2-nistp256 AAAA openrho-phone", 403, refusal = SshTerminals.KEY_NOT_THERE) }
        store.send(Action.MachineTrusted(machine.id, "SHA256:one"))
        assertEquals("SHA256:one", store.value(TerminalsSharedKeys.ownMachines).single().trusted)
        store.receive(matches = { it is Action.Listed && it.computerID == machine.id })
        assertEquals(Reach.KeyNotThere, store.state.computers.last().reach)
        says = { TerminalList("ready", listOf(window)) }
        store.send(Action.AskAgainTapped(machine.id))
        store.receive(matches = { it is Action.Listed && it.computerID == machine.id })
        assertEquals(Reach.Here, store.state.computers.last().reach)
        store.send(Action.MachineRemoved(machine.id))
        assertTrue(store.value(TerminalsSharedKeys.ownMachines).isEmpty())
        assertEquals(1, store.state.computers.size)
        store.send(Action.Disappeared)
        store.finish()
    }

    /** RHOBEAR's cloud as far as these tests ask it. */
    private class Cloud(var servers: String, var letsIn: Pair<Int, String> = 201 to """{"id":"k","servers":[{"id":"s1","keys":"on_server"}]}""") : Interceptor {
        val asked = mutableListOf<String>()
        override fun intercept(chain: Interceptor.Chain): Response {
            val request = chain.request()
            asked += request.method
            val (code, body) = if (request.method == "GET") 200 to "{\"keys\":[],\"servers\":$servers}" else letsIn
            return Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(code).message("").body(body.toResponseBody()).build()
        }
    }

    private val bought = """{"id":"s1","name":"Shop server","host":"192.0.2.7","port":22,"user":"space","hostKeys":["SHA256:one","SHA256:two"]}"""

    @Test fun aBoughtServerStandsThereAndLetsThePhoneInByItself() = runTest {
        val cloud = Cloud("[$bought]")
        var refusals = 2
        lists = { server ->
            if (server.isOwnMachine && refusals-- > 0) throw OpenCodeClientError("ecdsa-sha2-nistp256 AAAA openrho-phone", 403, refusal = SshTerminals.KEY_NOT_THERE)
            TerminalList("ready", listOf(window))
        }
        val clock = TestClock()
        val store = store(clock = clock, cloud = cloud)
        store.withDependencies { shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount(token = "t")) }
        store.send(Action.Task)
        store.receive(matches = { it is Action.ServersRead })
        val id = store.value(TerminalsSharedKeys.ownMachines).single().also { assertEquals(setOf("SHA256:one", "SHA256:two"), it.fingerprints) }.id
        assertEquals("Shop server", store.state.computers.last().name)
        assertTrue(store.state.computers.last().isBought)
        store.receive(matches = { it is Action.Listed && it.computerID == id })
        assertEquals(Reach.LettingIn, store.state.computers.last().reach)
        clock.advance(1.seconds)
        clock.advance(4.seconds)
        store.receive(matches = { it is Action.LetIn })
        assertEquals(Reach.Here, store.state.computers.last().reach)
        assertEquals(listOf("GET", "POST"), cloud.asked)
        store.withDependencies { shared(ServerSharedKeys.rhobearAccount).set(null) }
        store.send(Action.Disappeared)
        store.send(Action.Task)
        assertEquals("it goes with the account", listOf("Studio"), store.state.computers.map { it.name })
        assertTrue(store.value(TerminalsSharedKeys.ownMachines).isEmpty())
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun aBoughtServerThatStaysShutSaysSo() = runTest {
        val own = OwnMachine.of("Mine", "mine", "me")!!
        val cloud = Cloud("[$bought]", letsIn = 409 to """{"error":"too_many_ssh_keys"}""")
        lists = { if (it.isOwnMachine) throw OpenCodeClientError("a key", 403, refusal = SshTerminals.KEY_NOT_THERE) else TerminalList() }
        val clock = TestClock()
        val store = store(clock = clock, cloud = cloud)
        store.withDependencies {
            shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount(token = "t"))
            shared(TerminalsSharedKeys.ownMachines).set(listOf(own))
        }
        store.send(Action.Task)
        store.receive(matches = { it is Action.LetInFailed })
        assertEquals(Reach.NotLetIn, store.state.computers.last().reach)
        for ((keys, words) in listOf("offline" to R.string.terminals_server_not_yet, "not_supported" to R.string.terminals_server_too_old)) {
            cloud.letsIn = 201 to """{"servers":[{"id":"s1","keys":"$keys"}]}"""
            store.send(Action.AskAgainTapped(store.state.computers.last().id))
            store.receive(matches = { it is Action.LetInFailed })
            assertEquals(localized(words), store.state.computers.last().detail)
        }
        cloud.letsIn = 409 to """{"error":"ssh_key_exists"}"""
        store.send(Action.AskAgainTapped(store.state.computers.last().id))
        store.receive(matches = { it is Action.Listed && it.computerID == store.state.computers.last().id })
        repeat(5) { clock.advance(30.seconds) }
        store.receive(matches = { it is Action.LetIn })
        assertEquals(Reach.NotLetIn, store.state.computers.last().reach)
        assertEquals("the person's own machine stays", listOf(own.id), store.value(TerminalsSharedKeys.ownMachines).filter { it.boughtID == null }.map { it.id })
        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun thereIsNoWayPastAChangedMachine() = runTest {
        val machine = OwnMachine.of("Shop", "shop", "me")!!.copy(trusted = "SHA256:one")
        lists = { if (it.isOwnMachine) throw OpenCodeClientError("SHA256:two", 403, refusal = SshTerminals.CHANGED_SERVER) else TerminalList() }
        val store = store()
        store.send(Action.Task)
        store.receive(matches = { it is Action.Listed })
        store.send(Action.MachineAdded(machine, BroughtKey("a key")))
        assertEquals(mapOf(machine.id to "a key"), store.value(TerminalsSharedKeys.givenKeys))
        store.receive(matches = { it is Action.Listed && it.computerID == machine.id })
        assertEquals(Reach.ChangedServer, store.state.computers.last().reach)
        store.send(Action.MachineTrusted(machine.id, "SHA256:two"))
        assertEquals("SHA256:one", store.value(TerminalsSharedKeys.ownMachines).single().trusted)
        store.send(Action.MachineRemoved(machine.id))
        assertTrue("the key goes with its computer", store.value(TerminalsSharedKeys.givenKeys).isEmpty())
        store.send(Action.Disappeared)
        store.finish()
    }
}
