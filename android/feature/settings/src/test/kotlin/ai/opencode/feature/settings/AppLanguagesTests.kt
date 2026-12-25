package ai.opencode.feature.settings

import java.util.Locale
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppLanguagesTests {
    @Test
    fun `a language nobody who speaks it has read says so in the picker`() {
        assertTrue(AppLanguages.isMachineMade(Locale.forLanguageTag("ka")))
        assertTrue(AppLanguages.isMachineMade(Locale.forLanguageTag("si")))
        assertTrue(AppLanguages.isMachineMade(Locale.forLanguageTag("dz")))
    }

    @Test
    fun `the big languages and English carry no such note`() {
        for (tag in listOf("en", "de", "es", "fr", "ja", "ko", "zh-CN", "zh-TW", "hi", "pt-BR")) {
            assertFalse(tag, AppLanguages.isMachineMade(Locale.forLanguageTag(tag)))
        }
    }
}
