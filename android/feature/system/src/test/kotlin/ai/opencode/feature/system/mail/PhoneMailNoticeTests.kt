package ai.opencode.feature.system.mail

import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.system.SystemAction
import ai.opencode.feature.system.intents.SystemActionActivity
import ai.opencode.feature.system.intents.TerminalShortcut
import ai.opencode.local.mail.PhoneMailItem
import ai.opencode.local.mail.PhoneMailNews
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** What a notice of a mail says, and where it leads (the iOS test, by name). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class PhoneMailNoticeTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun mail(sender: String, subject: String) =
        PhoneMailItem(box = "1", id = subject, sender = sender, address = "a@b.de", subject = subject, at = 0, matters = true, line = "The model made this up")

    @Test fun theNoticeShowsTheMailAndNeverTheModelsLine() {
        assertNull(PhoneMailNotice.words(PhoneMailNews(emptyList(), 0), hidden = false))
        val one = PhoneMailNotice.words(PhoneMailNews(listOf(mail("Marta", "The quote")), 0), hidden = false)
        assertEquals(PhoneMailNotice.Words("Marta", "The quote"), one)
        val two = PhoneMailNotice.words(PhoneMailNews(listOf(mail("Marta", "The quote"), mail("Dad", "Call me")), 3), hidden = false)!!
        assertEquals("Marta: The quote\nDad: Call me", two.body)
        assertFalse("made this up" in two.title + two.body)
        val hidden = PhoneMailNotice.words(PhoneMailNews(listOf(mail("Marta", "The quote")), 0), hidden = true)!!
        assertFalse("Marta" in hidden.title + hidden.body || "quote" in hidden.title + hidden.body)
    }

    @Test fun aTapOpensTheMailPage() {
        val context = RuntimeEnvironment.getApplication()
        val action = SystemAction(destination = SystemAction.Destination.Mail)
        assertEquals(action, SystemActionActivity.action(SystemActionActivity.intent(context, action)))
    }

    @Test fun aTerminalsNoticeAndItsHomeScreenIconOpenThatTerminal() {
        val context = RuntimeEnvironment.getApplication()
        val action = SystemAction.terminal("http://studio.test:4096", "tmux:hq:@2")
        assertEquals(action, SystemActionActivity.action(SystemActionActivity.intent(context, action)))
        val icon = TerminalShortcut.shortcut(context, action, "claude-a")
        assertEquals("claude-a", icon.shortLabel)
        assertEquals(action, SystemActionActivity.action(icon.intent))
    }
}
