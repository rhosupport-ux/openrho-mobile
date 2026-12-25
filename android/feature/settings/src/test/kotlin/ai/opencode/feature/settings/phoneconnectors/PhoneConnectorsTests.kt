package ai.opencode.feature.settings.phoneconnectors

import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.settings.phoneconnectors.PhoneConnectorsFeature.Action
import ai.opencode.feature.settings.phoneconnectors.PhoneConnectorsFeature.State
import ai.opencode.local.PhoneConnectorCard
import ai.opencode.local.PhoneConnectorProblem
import ai.opencode.local.PhoneConnectorTool
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/** Settings › Connectors on this phone: the form and what a problem keeps (the iOS test, by name). */
class PhoneConnectorsTests {
    @get:Rule val isolation = TestIsolationRule()

    private val card = PhoneConnectorCard(
        id = "1",
        name = "one.test",
        address = "https://one.test/mcp",
        tools = listOf(PhoneConnectorTool("search", "search", JsonObject(emptyMap()))),
        on = setOf("search"),
    )

    @Test fun connectingClearsTheFieldsAndAProblemKeepsThem() = runTest {
        val failure = PhoneConnectorsAnswer.Failure(PhoneConnectorProblem("Nothing answered."))
        val success = PhoneConnectorsAnswer.Success(listOf(card))
        val answers = ArrayDeque(listOf(failure, success))
        val asked = mutableListOf<String>()
        val client = PhoneConnectorsClient(
            add = { address, key ->
                asked += "$address|$key"
                answers.removeFirst()
            },
        )
        val store = TestStore(State(), PhoneConnectorsFeature(), this) { this[PhoneConnectorsClient] = client }
        store.send(Action.AddTapped)
        store.send(Action.AddressChanged("one.test/mcp")) { it.copy(address = "one.test/mcp") }
        store.send(Action.KeyShown) { it.copy(showsKey = true) }
        store.send(Action.KeyChanged(" k ")) { it.copy(key = " k ") }
        store.send(Action.AddTapped) { it.copy(working = "adding") }
        store.receive(Action.Changed(failure)) {
            it.copy(working = null, problem = "Nothing answered.")
        }
        store.send(Action.AddTapped) {
            it.copy(working = "adding", problem = null)
        }
        store.receive(Action.Changed(success)) {
            it.copy(working = null, cards = listOf(card), address = "", key = "", showsKey = false)
        }
        assertEquals(listOf("one.test/mcp|k", "one.test/mcp|k"), asked)
        store.send(Action.RemoveTapped("1")) { it.copy(confirmingRemove = card) }
        store.send(Action.RemoveConfirmed) {
            it.copy(confirmingRemove = null, working = "1")
        }
        store.receive(Action.Changed(PhoneConnectorsAnswer.Success(emptyList()))) {
            it.copy(working = null, cards = emptyList())
        }
        store.finish()
    }

    @Test fun aClosedSignInPageIsCancelledByHand() = runTest {
        val client = PhoneConnectorsClient(add = { _, _ -> kotlinx.coroutines.awaitCancellation() })
        val store = TestStore(State(), PhoneConnectorsFeature(), this) { this[PhoneConnectorsClient] = client }
        store.send(Action.OursTapped) { it.copy(working = "adding") }
        store.send(Action.CancelTapped) { it.copy(working = null) }
        store.finish()
    }

    @Test fun signingOutTakesOnlyOurOwnConnectorAway() = runTest {
        val removed = mutableListOf<String>()
        val client = PhoneConnectorsClient(
            all = { listOf(card, card.copy(id = "2", address = PhoneConnectorCard.OURS)) },
            remove = { id ->
                removed += id
                PhoneConnectorsAnswer.Success(emptyList())
            },
        )
        client.forgetOurs()
        assertEquals(listOf("2"), removed)
    }
}
