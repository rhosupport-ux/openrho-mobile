package ai.opencode.feature.settings.atworknow

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.core.testing.eventually
import ai.opencode.feature.settings.atworknow.AtWorkNowFeature.Action
import ai.opencode.feature.settings.atworknow.AtWorkNowFeature.OpenRequest
import ai.opencode.feature.settings.atworknow.AtWorkNowFeature.Reach
import ai.opencode.feature.settings.atworknow.AtWorkNowFeature.Session
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.friendlyName
import ai.opencode.server.model.OpenCodeAtWorkInfo
import ai.opencode.server.model.OpenCodeServerHealth
import ai.opencode.server.model.OpenCodeSession
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import java.time.Instant
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlin.time.Duration.Companion.seconds
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Settings › At Work Now: every saved computer's agents, how each computer is doing, and the asking. */
class AtWorkNowTests {
    @get:Rule val isolation = TestIsolationRule()

    private val studio = OpenCodeServer(url = "http://10.0.0.4:4096", username = "opencode", password = "a", name = "Studio")
    private val laptop = OpenCodeServer(url = "http://192.168.1.20:4096", username = "opencode", password = "b", name = "Laptop")
    private val shed = OpenCodeServer(url = "http://10.0.0.9:4096", username = "opencode", password = "c", name = "Shed")
    private val now: Instant = Instant.ofEpochSecond(1_800_000_000)

    private fun session(id: String, title: String, directory: String = "/Users/me/house", parentID: String? = null) =
        OpenCodeSession(
            id = id,
            serverTitle = title,
            projectID = "proj",
            directory = directory,
            updatedAt = Instant.EPOCH,
            parentID = parentID,
        )

    private fun client(
        atWork: suspend (OpenCodeServer) -> OpenCodeAtWorkInfo,
        active: suspend (OpenCodeServer) -> Set<String> = { emptySet() },
        session: suspend (OpenCodeServer, String) -> OpenCodeSession = { _, _ ->
            throw OpenCodeClientError("Unstubbed")
        },
    ): OpenCodeClient = OpenCodeClient.testValue.copy(
        atWorkInfo = atWork,
        activeSessionIDs = active,
        atWorkSession = session,
    )

    private fun TestScope.store(
        current: OpenCodeServer?,
        saved: List<OpenCodeServer> = emptyList(),
        clock: TestClock = TestClock(),
        client: OpenCodeClient = OpenCodeClient.testValue,
        date: Instant = now,
    ): TestStore<AtWorkNowFeature.State, AtWorkNowFeature.Action> = TestStore(
        AtWorkNowFeature.State.of(current, saved),
        AtWorkNowFeature(),
        this,
    ) {
        this[Clock] = clock
        this[DateClient] = DateClient { date }
        this[OpenCodeClient] = client
    }

    @Test fun healthComplete() = runTest {
        val health = OpenCodeServerHealth(
            cpu = OpenCodeServerHealth.Cpu(16, 0.42),
            memory = OpenCodeServerHealth.Space(64_000_000_000, 18_000_000_000),
            disk = OpenCodeServerHealth.Space(500_000_000_000, 212_000_000_000),
        )
        val store = store(studio, client = client(atWork = { OpenCodeAtWorkInfo(it, health) }))
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(matches = { it is Action.Asked })

        val computer = store.state.computers.first()
        assertEquals(health, computer.health)
        assertEquals(Reach.Quiet, computer.reach)
        assertEquals(now, computer.lastSeen)
        assertFalse(store.state.isLoading)
        assertEquals("42% busy", AtWorkNowFeature.percentWords(0.42))
        assertEquals(18.0 / 64.0, AtWorkNowFeature.freeFraction(health.memory)!!, 0.0001)
        assertTrue(AtWorkNowFeature.spaceWords(health.memory).first.contains("of"))
        assertFalse(AtWorkNowFeature.spaceWords(health.memory).second)

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun healthWithoutBusy() = runTest {
        val clock = TestClock()
        val asks = AtomicInteger(0)
        val health = OpenCodeServerHealth(cpu = OpenCodeServerHealth.Cpu(16, null))
        val store = store(
            studio,
            clock = clock,
            client = client(atWork = {
                asks.incrementAndGet()
                OpenCodeAtWorkInfo(it, health)
            }),
        )
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(matches = { it is Action.Asked })
        assertEquals(1, asks.get())
        assertNull(store.state.computers.first().health?.cpu?.busy)

        clock.advance(by = 2.seconds)
        store.receive(Action.AskAgain(studio.persistenceID))
        store.receive(matches = { it is Action.Asked })
        assertEquals(2, asks.get())

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun healthMissing() = runTest {
        val store = store(
            studio,
            client = client(
                atWork = { OpenCodeAtWorkInfo(it, null) },
                active = { setOf("ses_1") },
                session = { _, id -> session(id, "Fix the roof") },
            ),
        )
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(matches = { it is Action.Asked })
        store.receive(matches = { it is Action.SessionRead })

        val computer = store.state.computers.first()
        assertNull(computer.health)
        assertEquals(Reach.AtWork, computer.reach)
        assertTrue(AtWorkNowFeature.showsUpdateLine(computer))
        assertEquals(listOf(Session("ses_1", "Fix the roof", "house", 0)), computer.sessionsAtWork)

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun healthWithUnknownFields() = runTest {
        val json = """
            {
              "version": "1.2.3",
              "pid": 42,
              "urls": ["http://10.0.0.4:4096"],
              "health": {
                "cpu": {"cores": 8, "busy": 0.5, "load": 1.2},
                "memory": {"total": 1000, "free": 500, "swap": 7},
                "disk": {"total": 2000, "free": 100, "mount": "/"},
                "gpu": {"name": "made up"},
                "askedAt": "now"
              },
              "anotherField": true
            }
        """.trimIndent()
        WireFixture(scheme = "http") { request ->
            if (request.route == "GET /api/info") Reply.Json(200, json) else Reply.status(404)
        }.use { fixture ->
            val info = OpenCodeClient.liveValue.atWorkInfo(
                OpenCodeServer(url = fixture.url, username = "user", password = "secret"),
            )
            assertEquals(8, info.health?.cpu?.cores)
            assertEquals(0.5, info.health?.cpu?.busy!!, 0.0001)
            assertEquals(500L, info.health?.memory?.free)
            assertEquals(2000L, info.health?.disk?.total)
        }
    }

    @Test fun oneComputerDeadAmongThree() = runTest {
        val store = store(
            studio,
            saved = listOf(laptop, shed),
            client = client(atWork = { server ->
                if (server.friendlyName == "Laptop") throw OpenCodeClientError(OpenCodeClientError.UNREACHABLE_MESSAGE)
                OpenCodeAtWorkInfo(server, null)
            }),
        )
        store.exhaustive = false
        store.send(Action.Task)
        assertTrue(store.state.computers.all { it.isAsking })
        repeat(3) { store.receive(matches = { it is Action.Asked }) }

        assertEquals(listOf("Studio", "Laptop", "Shed"), store.state.computers.map { it.name })
        val laptopBlock = store.state.computers.first { it.name == "Laptop" }
        assertEquals(Reach.Off, laptopBlock.reach)
        assertTrue(laptopBlock.lastAskFailed)
        assertNull(laptopBlock.lastSeen)
        assertTrue(store.state.computers.filter { it.name != "Laptop" }.all { it.reach == Reach.Quiet })
        assertTrue(store.state.computers.filter { it.name != "Laptop" }.all { it.lastSeen == now })

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun helperWithItsParent() = runTest {
        val store = store(
            studio,
            client = client(
                atWork = { OpenCodeAtWorkInfo(it, null) },
                active = { setOf("ses_root", "ses_child") },
                session = { _, id ->
                    if (id == "ses_child") session(id, "Check the tiles", parentID = "ses_root")
                    else session(id, "Fix the roof")
                },
            ),
        )
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(matches = { it is Action.Asked })
        repeat(2) { store.receive(matches = { it is Action.SessionRead }) }

        assertEquals(
            listOf(Session("ses_root", "Fix the roof", "house", 1)),
            store.state.computers.first().sessionsAtWork,
        )

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun helperWithoutItsParent() = runTest {
        val store = store(
            studio,
            client = client(
                atWork = { OpenCodeAtWorkInfo(it, null) },
                active = { setOf("ses_child") },
                session = { _, id ->
                    if (id == "ses_child") session(id, "Check the tiles", parentID = "ses_root")
                    else session(id, "Fix the roof")
                },
            ),
        )
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(matches = { it is Action.Asked })
        repeat(2) { store.receive(matches = { it is Action.SessionRead }) }

        assertEquals(
            listOf(Session("ses_root", "Fix the roof", "house", 1)),
            store.state.computers.first().sessionsAtWork,
        )

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun askingStopsWhenThePageGoes() = runTest {
        val clock = TestClock()
        val asks = AtomicInteger(0)
        val store = store(
            studio,
            clock = clock,
            client = client(atWork = {
                asks.incrementAndGet()
                OpenCodeAtWorkInfo(it, null)
            }),
        )
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(matches = { it is Action.Asked })
        assertEquals(1, asks.get())

        store.send(Action.Disappeared)
        assertFalse(store.state.isLoopRunning)
        clock.advance(by = 10.seconds)
        assertEquals(1, asks.get())

        store.finish()
    }

    @Test fun unreadableSessionWaitsForTheNextAsk() = runTest {
        val reads = AtomicInteger(0)
        val store = store(
            studio,
            client = client(
                atWork = { OpenCodeAtWorkInfo(it, null) },
                active = { setOf("ses_gone") },
                session = { _, _ ->
                    reads.incrementAndGet()
                    throw OpenCodeClientError("Gone")
                },
            ),
        )
        store.exhaustive = false
        store.send(Action.Task)
        store.receive(matches = { it is Action.Asked })
        store.receive(matches = { it is Action.SessionRead })
        assertEquals(emptySet<String>(), store.state.computers.first().reading)
        assertEquals(1, reads.get())

        store.send(Action.Tick)
        store.receive(matches = { it is Action.Asked })
        store.receive(matches = { it is Action.SessionRead })
        assertEquals(2, reads.get())

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun neverTwoAsksAtOnce() = runTest {
        val asks = AtomicInteger(0)
        val gate = CompletableDeferred<Unit>()
        val store = store(
            studio,
            client = client(atWork = {
                asks.incrementAndGet()
                gate.await()
                OpenCodeAtWorkInfo(it, null)
            }),
        )
        store.exhaustive = false
        store.send(Action.Task)
        assertTrue(store.state.computers.first().isAsking)
        assertTrue(eventually(yield = true) { asks.get() == 1 })
        store.send(Action.Tick)
        assertEquals(1, asks.get())

        gate.complete(Unit)
        store.receive(matches = { it is Action.Asked })
        assertFalse(store.state.computers.first().isAsking)

        store.send(Action.Tick)
        assertEquals(2, asks.get())
        store.receive(matches = { it is Action.Asked })

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun switchThenOpen() = runTest {
        val store = store(
            studio,
            saved = listOf(laptop),
            client = client(
                atWork = { OpenCodeAtWorkInfo(it, null) },
                active = { server -> if (server.friendlyName == "Laptop") setOf("ses_2") else emptySet() },
                session = { _, id -> session(id, "Check the tiles") },
            ),
        )
        store.exhaustive = false
        store.send(Action.Task)
        repeat(2) { store.receive(matches = { it is Action.Asked }) }

        store.send(Action.SessionTapped(laptop.persistenceID, "ses_2"))
        assertEquals(OpenRequest(laptop, "ses_2"), store.state.openRequest)

        store.send(Action.OpenHandled)
        assertNull(store.state.openRequest)

        store.send(Action.Disappeared)
        store.finish()
    }

    @Test fun memoryCountsAsItIsSold() {
        val space = OpenCodeServerHealth.Space(64L shl 30, 32L shl 30)
        assertEquals("32 GB of 64 GB free", AtWorkNowFeature.spaceWords(space, memory = true).first)
    }

    @Test fun lowMemoryWord() {
        val low = OpenCodeServerHealth.Space(64_000_000_000, 3_000_000_000)
        val plenty = OpenCodeServerHealth.Space(64_000_000_000, 30_000_000_000)
        assertTrue(AtWorkNowFeature.spaceWords(low).second)
        assertEquals("3 GB of 64 GB free", AtWorkNowFeature.spaceWords(low).first)
        assertFalse(AtWorkNowFeature.spaceWords(plenty).second)
        assertEquals("Not known", AtWorkNowFeature.spaceWords(null).first)
    }

    @Test fun order() {
        val state = AtWorkNowFeature.State.of(studio, listOf(shed, laptop))
        assertEquals(listOf("Studio", "Laptop", "Shed"), state.computers.map { it.name })
        assertTrue(state.computers.first().isCurrent)
        assertTrue(state.computers.drop(1).none { it.isCurrent })

        val withoutCurrent = AtWorkNowFeature.State.of(null, listOf(shed, laptop))
        assertEquals(listOf("Laptop", "Shed"), withoutCurrent.computers.map { it.name })
        assertTrue(withoutCurrent.isLoading)

        val none = AtWorkNowFeature.State.of(null, emptyList())
        assertTrue(none.computers.isEmpty())
        assertFalse(none.isLoading)
    }

    @Test fun lastSeenWords() {
        assertEquals("2 min ago", AtWorkNowFeature.relativeWords(now, now.plusSeconds(120)))
        assertEquals("just now", AtWorkNowFeature.relativeWords(now, now.plusSeconds(30)))
        assertEquals("1 h ago", AtWorkNowFeature.relativeWords(now, now.plusSeconds(3_600)))
    }
}
