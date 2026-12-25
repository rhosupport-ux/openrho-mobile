package ai.opencode.feature.settings

import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class LicensesTests {
    /** The MIT license asks for its notice inside the app. */
    @Test
    fun theAppCarriesItsLicenses() {
        val parts = licenseParts(File("../../core/src/main/assets/licenses/licenses.txt").readText())
        assertTrue(parts.first().startsWith("OpenCode Mobile"))
        assertTrue(parts.first().contains("Copyright (c) 2026 Anomaly"))
        for (name in listOf("sherpa-onnx", "ONNX Runtime", "Alba MacKenna", "OkHttp", "WebRTC", "JLaTeXMath")) {
            assertTrue(name, parts.any { it.contains(name) })
        }
    }
}
