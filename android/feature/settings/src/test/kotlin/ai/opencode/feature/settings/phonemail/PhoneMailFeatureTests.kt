package ai.opencode.feature.settings.phonemail

import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.settings.phonemail.PhoneMailFeature.Action
import ai.opencode.feature.settings.phonemail.PhoneMailFeature.State
import ai.opencode.feature.settings.phonemail.PhoneMailFeature.Work
import ai.opencode.local.mail.PhoneMail
import ai.opencode.local.mail.PhoneMailItem
import ai.opencode.local.mail.PhoneMailbox
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Settings › Mail on this phone: the form and what a problem keeps (the iOS test, by name). */
class PhoneMailFeatureTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test fun addingClearsTheFieldsAndAProblemKeepsThem() = runTest {
        val answers = ArrayDeque(listOf("It didn’t take it.", null))
        val asked = mutableListOf<String>()
        var sorted = 0
        val client = PhoneMailClient(
            add = { address, password, host, port ->
                asked += "$address|$password|$host|$port"
                answers.removeFirst()
            },
            sort = { sorted++ },
        )
        val store = TestStore(State(), PhoneMailFeature(), this) { this[PhoneMailClient] = client }
        store.send(Action.AddTapped)
        store.send(Action.AddressChanged(" me@gmail.com ")) { it.copy(address = " me@gmail.com ") }
        store.send(Action.PasswordChanged("abcd")) { it.copy(password = "abcd") }
        store.send(Action.AddTapped) { it.copy(working = Work.Adding) }
        store.receive(Action.Added("It didn’t take it.")) { it.copy(working = null, problem = "It didn’t take it.") }
        store.send(Action.AddTapped) { it.copy(working = Work.Adding, problem = null) }
        store.receive(Action.Added(null)) { it.copy(working = Work.Checking, address = "", password = "") }
        store.receive(Action.Checked) { it.copy(working = null) }
        assertEquals(listOf("me@gmail.com|abcd|imap.gmail.com|993", "me@gmail.com|abcd|imap.gmail.com|993"), asked)
        assertEquals(1, sorted)
        store.finish()
    }

    @Test fun anUnknownCompanyNeedsItsServer() {
        val own = State(address = "me@shop.example", password = "x")
        assertTrue(own.asksServer)
        assertFalse(own.canAdd)
        assertTrue(own.copy(host = "mail.shop.example").canAdd)
        assertFalse(own.copy(host = "https://mail.shop.example").canAdd)
        assertFalse(own.copy(host = "mail.shop.example", port = "99999").canAdd)
        assertFalse(State(address = "me@", password = "x").asksServer)
        val outlook = State(address = "me@outlook.com", password = "x")
        assertFalse(outlook.takesPassword)
        assertFalse(outlook.canAdd)
    }

    @Test fun switchingItOnAsksForNoticesAndLeavingForgetsThePassword() = runTest {
        val turned = mutableListOf<Boolean>()
        val client = PhoneMailClient(checkByItself = { turned += it }, mayNotify = { ask -> !ask })
        val store = TestStore(State(password = "abcd"), PhoneMailFeature(), this) { this[PhoneMailClient] = client }
        store.send(Action.ByItselfChanged(true))
        store.receive(Action.Allowed(hasModel = true, mayNotify = false)) { it.copy(mayNotify = false) }
        store.send(Action.Disappeared) { it.copy(password = "") }
        assertEquals(listOf(true), turned)
        store.finish()
    }

    @Test fun removingAsksFirst() = runTest {
        val removed = mutableListOf<String>()
        val box = PhoneMailbox(id = "1", address = "me@shop.example", host = "mail.shop.example")
        val item = PhoneMailItem(box = "1", id = "1/1/1", sender = "A", address = "a@b.de", subject = "x", at = 0, matters = false)
        val client = PhoneMailClient(remove = { removed += it })
        val state = State(mail = PhoneMail(boxes = listOf(box), items = listOf(item)))
        assertEquals(listOf(item), state.rest)
        val store = TestStore(state, PhoneMailFeature(), this) { this[PhoneMailClient] = client }
        store.send(Action.RemoveTapped("1")) { it.copy(confirmingRemove = box) }
        store.send(Action.RemoveCancelled) { it.copy(confirmingRemove = null) }
        store.send(Action.RemoveTapped("1")) { it.copy(confirmingRemove = box) }
        store.send(Action.RemoveConfirmed) { it.copy(confirmingRemove = null) }
        store.finish()
        assertEquals(listOf("1"), removed)
    }
}
