package ai.opencode.server.model

import ai.opencode.core.testing.TestIsolationRule
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class ChatConnectorsModelTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun chat(vararg items: ChatConnector, most: Int = 1_000, finding: Int = 120) =
        ChatConnectors(connectors = items.toList(), most = most, finding = finding)

    @Test
    fun onlyWhatIsOnAndConnectedAddsToAnAnswer() {
        val list = chat(
            ChatConnector(server = "a", name = "A", connected = true, on = true, tokens = 200),
            ChatConnector(server = "b", name = "B", connected = true, on = false, tokens = 300),
            ChatConnector(server = "c", name = "C", connected = false, on = true, tokens = 400),
        )
        assertEquals(200, costOf(list))
    }

    @Test
    fun aboveTheLimitFindingTheToolsCostsTheFixedAmount() {
        val list = chat(
            ChatConnector(server = "a", name = "A", connected = true, on = true, tokens = 900),
            ChatConnector(server = "b", name = "B", connected = true, on = true, tokens = 200),
        )
        assertEquals(120, costOf(list))
    }

    @Test
    fun turningOneOnShowsBeforeTheComputerAnswers() {
        val list = chat(
            ChatConnector(server = "a", name = "A", connected = true, on = false, tokens = 10),
            ChatConnector(server = "b", name = "B", connected = true, on = true, tokens = 20),
        )
        val next = turned(list, "a", true)
        assertEquals(true, next.connectors[0].on)
        assertEquals(true, next.connectors[1].on)
        assertEquals(false, turned(list, "b", false).connectors[1].on)
        assertEquals(10, next.connectors[0].tokens)
    }

    @Test
    fun aNumberAPersonTakesInAtOnce() {
        assertEquals(290, about(293))
        assertEquals(1200, about(1_239))
        assertEquals(10, about(0))
        assertEquals(10, about(5))
        assertEquals(1_000, about(1_000))
    }
}
