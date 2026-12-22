package ai.opencode.server

import ai.opencode.core.testing.TestIsolationRule
import kotlinx.coroutines.test.runTest
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger

/** A Google Play install uploads no diagnostics to the upstream log server (privacy policy #p-openrho). */
class DeveloperModeUploadsGateTests {
    @get:Rule val isolation = TestIsolationRule()

    @After fun restore() { DeveloperModeUploads.client = null }

    @Test
    fun aBuildThatIsNotInternalUploadsNothing() = runTest {
        // No app context: InternalBuild.isEnabled is false, as for a Play install.
        val calls = AtomicInteger()
        DeveloperModeUploads.client = OkHttpClient.Builder().addInterceptor { chain ->
            calls.incrementAndGet()
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(201).message("Created")
                .body(ByteArray(0).toResponseBody()).build()
        }.build()
        assertFalse(DeveloperModeUploads.uploadVoiceLog(UUID.randomUUID(), "{}".toByteArray()))
        assertEquals("nothing is sent to the log server", 0, calls.get())
    }
}
