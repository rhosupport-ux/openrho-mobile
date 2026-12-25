package ai.opencode.server.live

import ai.opencode.server.model.StartAnswers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AboutYouTests {
    private val answers = StartAnswers(job = "business", view = "results")

    @Test
    fun aComputerThatKnowsNothingHearsAll() = assertEquals(
        """{"account":null,"revision":null,"fields":{"role":"business_owner","view_mode":"results","answers":{"remember":true}}}""",
        aboutYouChange(AboutYouState(), answers, replaces = false).toString(),
    )

    @Test
    fun whatTheComputerKnowsStaysUnlessItWasChangedOnPurpose() {
        val known = AboutYouState("acc", AboutYouState.Profile(role = "maker", view = "results", answers = AboutYouState.Apps(AboutYouState.Own(false)), revision = "r1"))
        assertNull(aboutYouChange(known, answers, replaces = false))
        assertEquals(
            """{"account":"acc","revision":"r1","fields":{"role":"business_owner"}}""",
            aboutYouChange(known, answers, replaces = true).toString(),
        )
    }
}
