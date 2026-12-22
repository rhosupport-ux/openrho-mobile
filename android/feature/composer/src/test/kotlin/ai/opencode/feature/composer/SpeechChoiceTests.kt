package ai.opencode.feature.composer

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/** Which of the phone's recognizers a dictation uses, and in which language. */
class SpeechChoiceTests {
    private fun onDevice(languages: List<String>?, offered: Boolean = true, normal: Boolean = true, current: Locale = Locale.US) =
        recognizesOnDevice(offered, languages, hasNormalRecognizer = normal, current = current)

    /** A real Unisoc T606 phone on Android 13 offers on-device speech, won't list its languages, then has none. */
    @Test fun aPhoneThatWontSayItsLanguagesUsesItsNormalRecognizer() = assertFalse(onDevice(languages = null))

    /** Android 13's own virtual phone answers with an empty list. */
    @Test fun aPhoneThatListsNoLanguageUsesItsNormalRecognizer() = assertFalse(onDevice(languages = emptyList()))

    @Test fun aPhoneWithoutThePersonsLanguageUsesItsNormalRecognizerInThatLanguage() =
        assertFalse(onDevice(languages = listOf("en-US", "de-DE"), current = Locale.FRANCE))

    @Test fun aPhoneWithThePersonsLanguageStaysOnDevice() {
        assertTrue(onDevice(languages = listOf("de-DE", "en-US")))
        assertTrue("another region of it will do", onDevice(languages = listOf("en-US"), current = Locale.UK))
    }

    /** With nothing else to try, on-device is still worth the attempt. */
    @Test fun onDeviceIsKeptWhenItIsTheOnlyRecognizer() {
        assertTrue(onDevice(languages = null, normal = false))
        assertTrue(onDevice(languages = listOf("en-US"), normal = false, current = Locale.FRANCE))
    }

    @Test fun aPhoneWithoutOnDeviceSpeechNeverUsesIt() = assertFalse(onDevice(languages = null, offered = false))

    @Test fun theLanguageIsThePersonsOwnThenAnotherRegionOfIt() {
        assertEquals("en-GB", matchingLocale(listOf("en-US", "en-gb"), Locale.UK))
        assertEquals("en-US", matchingLocale(listOf("de-DE", "en-US"), Locale.UK))
        assertNull(matchingLocale(listOf("de-DE"), Locale.UK))
    }
}
