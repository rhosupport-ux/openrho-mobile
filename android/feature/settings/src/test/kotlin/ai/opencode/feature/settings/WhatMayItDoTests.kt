package ai.opencode.feature.settings

import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.settings.WhatMayItDoFeature.Action
import ai.opencode.feature.settings.WhatMayItDoFeature.Page
import ai.opencode.feature.settings.WhatMayItDoFeature.State
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.GuardGrant
import ai.opencode.server.model.GuardMode
import ai.opencode.server.model.GuardState
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

/** iOS `WhatMayItDoTests`. */
class WhatMayItDoTests {
    @get:Rule val isolation = TestIsolationRule()

    private val server = OpenCodeServer(url = "http://127.0.0.1:9", username = "", password = "")
    private val folder = GuardGrant(id = "g1", allows = "git push", scope = "folder", folder = "/home/me/shop")
    private val everywhere = GuardGrant(id = "g2", allows = "npm install", scope = "everywhere")
    private val big = GuardState(GuardState.Choice(GuardMode.Big), from = "everything")

    @Test
    fun theListLoadsAndOneYesIsTakenBack() = runTest {
        val removed = mutableListOf<String>()
        val page = Page(big, listOf(folder, everywhere))
        val store = TestStore(State(server), WhatMayItDoFeature(), this) {
            this[HapticsClient] = HapticsRecorder().client
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                guardEverywhere = { big },
                guardGrants = { page.grants },
                removeGuardGrant = { _, id -> removed += id },
            )
        }
        store.send(Action.Task) { it.copy(isLoading = true) }
        store.receive(Action.Loaded(Result.success(page))) { it.copy(isLoading = false, hasLoaded = true, everywhere = big, grants = page.grants) }
        store.send(Action.TakenBack(folder)) { it.copy(grants = listOf(everywhere)) }
        store.finish()
        assertEquals(listOf("g1"), removed)
    }

    @Test
    fun aYesTheComputerKeptStandsInTheListAgain() = runTest {
        val failure = OpenCodeClientError("Your computer can’t be reached.")
        val store = TestStore(State(server, grants = listOf(folder, everywhere)), WhatMayItDoFeature(), this) {
            this[HapticsClient] = HapticsRecorder().client
            this[OpenCodeClient] = this[OpenCodeClient].copy(removeGuardGrant = { _, _ -> throw failure })
        }
        store.send(Action.TakenBack(folder)) { it.copy(grants = listOf(everywhere)) }
        store.receive(Action.TakeBackFailed(folder, 0, failure)) { it.copy(grants = listOf(folder, everywhere), error = failure.message) }
    }

    @Test
    fun anOlderComputerSaysSoInsteadOfAnEmptyList() = runTest {
        val store = TestStore(State(server), WhatMayItDoFeature(), this) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(guardEverywhere = { null })
        }
        store.send(Action.Task) { it.copy(isLoading = true) }
        store.receive(Action.Loaded(Result.success(Page()))) { it.copy(isLoading = false, hasLoaded = true) }
    }
}
