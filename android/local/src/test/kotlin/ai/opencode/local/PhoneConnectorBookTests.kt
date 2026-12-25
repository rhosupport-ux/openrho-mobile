package ai.opencode.local

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.engine.PhoneTool
import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** The person's connectors and which tools are on (the iOS PhoneConnectorsTests, by name). */
class PhoneConnectorBookTests {
    @get:Rule val isolation = TestIsolationRule()

    @get:Rule val temporary = TemporaryFolder()

    private fun tools(vararg names: String): List<PhoneConnectorTool> =
        names.map { PhoneConnectorTool(it, it, JsonObject(emptyMap()), onlyReads = false) }

    private fun book(
        file: File,
        keys: PhoneConnectorKeys = PhoneConnectorKeys(),
        changes: AtomicInteger = AtomicInteger(),
        forgotten: MutableList<String> = mutableListOf(),
        list: suspend (PhoneConnectorCard) -> List<PhoneConnectorTool>,
    ) = PhoneConnectorBook(
        file = file,
        keys = keys,
        reach = PhoneConnectorReach(
            list = list,
            tool = { _, tool, name -> PhoneTool(name, tool.summary, tool.schema, PhoneTool.Effect.Writes) { "" } },
            forget = { card -> forgotten += card.name },
        ),
        changed = { changes.incrementAndGet() },
    )

    private fun place(): File = File(temporary.newFolder(), "connectors.json")

    @Test fun aSmallConnectorIsOnAtOnceAndStaysAfterAReopen() = runTest {
        val file = place()
        val changes = AtomicInteger()
        val first = book(file, changes = changes) { _ -> tools("search", "read") }
        first.add(" Mcp.Example.com/mcp ", key = "")
        val card = first.all().first()
        assertEquals("https://mcp.example.com/mcp", card.address)
        assertEquals("example.com", card.name)
        assertEquals(setOf("search", "read"), card.on)
        assertEquals(1, changes.get())
        val again = book(file) { _ -> emptyList() }
        assertEquals(listOf(card), again.all())
        assertEquals(listOf("search", "read"), again.tools().map { it.name })
    }

    @Test fun neverMoreThanEightToolsAndOnlyPickedOnes() = runTest {
        val many = book(place()) { _ -> tools(*(1..12).map { "tool$it" }.toTypedArray()) }
        many.add("https://big.test/mcp", key = "")
        val id = many.all().first().id
        assertTrue(many.tools().isEmpty())
        for (number in 1..8) many.turn("tool$number", on = true, connector = id)
        assertEquals(8, many.tools().size)
        assertTrue(runCatching { many.turn("tool9", on = true, connector = id) }.exceptionOrNull() is PhoneConnectorProblem)
        many.turn("tool1", on = false, connector = id)
        many.turn("tool9", on = true, connector = id)
        assertEquals(
            listOf("tool2", "tool3", "tool4", "tool5", "tool6", "tool7", "tool8", "tool9"),
            many.tools().map { it.name },
        )
    }

    @Test fun aKeyNeverTravelsInTheClear() = runTest {
        val book = book(place()) { _ -> tools("search") }
        val error = runCatching { book.add("http://mcp.example.com/mcp", key = "secret") }.exceptionOrNull()
        assertTrue(error is PhoneConnectorProblem)
        assertTrue(book.all().isEmpty())
        book.add("http://127.0.0.1:4096/mcp", key = "")
        assertEquals(1, book.all().size)
    }

    @Test fun twoToolsOfOneNameStayApart() = runTest {
        val two = book(place()) { _ -> tools("search") }
        two.add("https://one.test/mcp", key = "")
        two.add("https://two.test/mcp", key = "")
        assertEquals(listOf("search", "search_2"), two.tools().map { it.name })
    }

    @Test fun aFailedOneLeavesNothingBehind() = runTest {
        val keys = PhoneConnectorKeys()
        val forgotten = mutableListOf<String>()
        var id: String? = null
        val failing = book(place(), keys = keys, forgotten = forgotten) { card ->
            id = card.id
            assertEquals("secret", keys.read(card.id))
            throw PhoneConnectorError.NoAnswer
        }
        assertTrue(runCatching { failing.add("https://gone.test/mcp", key = "secret") }.exceptionOrNull() is PhoneConnectorError)
        assertTrue(failing.all().isEmpty())
        assertNull(keys.read(requireNotNull(id)))
        assertEquals(listOf("gone.test"), forgotten)
        assertTrue(runCatching { failing.add("not an address", key = "") }.exceptionOrNull() is PhoneConnectorProblem)
    }

    @Test fun checkingAgainKeepsTheSwitchesAndStartsNewToolsOff() = runTest {
        var names = listOf("search", "read")
        val changing = book(place()) { _ -> tools(*names.toTypedArray()) }
        changing.add("https://one.test/mcp", key = "")
        val id = changing.all().first().id
        names = listOf("search", "send")
        changing.renew(id)
        val card = changing.all().first()
        assertEquals(listOf("search", "send"), card.tools.map { it.name })
        assertEquals(setOf("search"), card.on)
        changing.remove(id)
        assertTrue(changing.all().isEmpty())
    }

    @Test fun nothingSecretIsInTheFile() = runTest {
        val file = place()
        val book = book(file) { _ -> tools("search") }
        book.add("https://one.test/mcp", key = "a-very-secret-key")
        val text = file.readText()
        assertTrue("The key is not in the file", !text.contains("a-very-secret-key"))
        assertTrue("The key stays in the keychain", book.all().first().hasKey)
    }
}