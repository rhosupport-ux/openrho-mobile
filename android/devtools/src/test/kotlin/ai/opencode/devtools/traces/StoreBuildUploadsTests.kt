package ai.opencode.devtools.traces

import ai.opencode.core.dependencies.withDependencies
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.core.tuning.DeveloperMode
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/**
 * Report a Problem is for internal builds: Developer Mode on a Google Play install offers none.
 * JVM tests have no app context, so InternalBuild.isEnabled is false, as for a Play install.
 */
class StoreBuildUploadsTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test
    fun developerModeOnAStoreBuildOffersNoReport() = runBlocking {
        val shared = SharedStore.inMemory()
        shared.reference(SharedKeys.developerMode).set(true)
        withDependencies({ this[SharedStore] = shared }) {
            assertTrue(DeveloperMode.isEnabled)
            assertFalse("Report a Problem is not offered", DeveloperMode.reportsProblems)
        }
        val enabled = withDependencies({ this[SharedStore] = shared }) { ProblemReporting.liveValue.isEnabled() }
        assertFalse("the live switch is off", enabled)
    }
}
