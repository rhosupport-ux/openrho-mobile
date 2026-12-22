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
 * A Google Play install never uploads to the upstream log servers, so Developer Mode there offers
 * nothing that depends on an upload: no Report a Problem that could only fail.
 * JVM tests have no app context, so InternalBuild.isEnabled is false, as for a Play install.
 */
class StoreBuildUploadsTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test
    fun developerModeOnAStoreBuildMakesNoUploadsAndOffersNoReport() = runBlocking {
        val shared = SharedStore.inMemory()
        shared.reference(SharedKeys.developerMode).set(true)
        withDependencies({ this[SharedStore] = shared }) {
            assertTrue(DeveloperMode.isEnabled)
            assertFalse("uploads stay off", DeveloperMode.uploads)
            assertFalse("Report a Problem is not offered", DeveloperMode.reportsProblems)
        }
        val enabled = withDependencies({ this[SharedStore] = shared }) { TraceUploader.liveValue.isEnabled() }
        assertFalse("the live uploader is off", enabled)
    }
}
