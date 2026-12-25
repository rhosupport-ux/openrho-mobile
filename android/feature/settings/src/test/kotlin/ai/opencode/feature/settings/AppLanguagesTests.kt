package ai.opencode.feature.settings

import java.util.Locale
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppLanguagesTests {
    @Test
    fun `a language nobody who speaks it has read says so in the picker`() {
        for (tag in listOf("ka", "si", "dz", "de", "es", "fr", "ja", "ko", "zh-CN", "zh-TW", "hi", "pt-BR", "ru")) {
            assertTrue(tag, AppLanguages.isMachineMade(Locale.forLanguageTag(tag)))
        }
    }

    @Test
    fun `English carries no such note`() {
        assertFalse(AppLanguages.isMachineMade(Locale.forLanguageTag("en")))
        assertFalse(AppLanguages.isMachineMade(Locale.forLanguageTag("en-GB")))
    }
}
