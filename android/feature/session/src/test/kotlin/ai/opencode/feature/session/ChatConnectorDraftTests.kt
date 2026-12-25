package ai.opencode.feature.session

import ai.opencode.core.testing.TestIsolationRule
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class ChatConnectorDraftTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test
    fun choicesAreKeptInTheOrderTheyWereTurnedOn() {
        var draft = emptyList<String>()
        draft = chatConnectorDraft(draft, "notion", true)
        draft = chatConnectorDraft(draft, "linear", true)
        assertEquals(listOf("notion", "linear"), draft)
        // Turning one on again moves it to the end, the latest choice.
        draft = chatConnectorDraft(draft, "notion", true)
        assertEquals(listOf("linear", "notion"), draft)
        draft = chatConnectorDraft(draft, "linear", false)
        assertEquals(listOf("notion"), draft)
        assertEquals(emptyList<String>(), chatConnectorDraft(draft, "notion", false))
    }
}
