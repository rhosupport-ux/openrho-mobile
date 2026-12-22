package ai.opencode.feature.composer

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which of the phone's recognizers a dictation uses. */
class SpeechChoiceTests {
    /** A real Unisoc T606 phone on Android 13 offers on-device speech, won't list its languages, then has none. */
    @Test fun aPhoneThatWontSayItsLanguagesUsesItsNormalRecognizer() {
        assertFalse(recognizesOnDevice(offered = true, listsLanguages = false, hasNormalRecognizer = true))
    }

    @Test fun aPhoneThatListsItsLanguagesStaysOnDevice() {
        assertTrue(recognizesOnDevice(offered = true, listsLanguages = true, hasNormalRecognizer = true))
    }

    /** With nothing else to try, on-device is still worth the attempt. */
    @Test fun onDeviceIsKeptWhenItIsTheOnlyRecognizer() {
        assertTrue(recognizesOnDevice(offered = true, listsLanguages = false, hasNormalRecognizer = false))
    }

    @Test fun aPhoneWithoutOnDeviceSpeechNeverUsesIt() {
        assertFalse(recognizesOnDevice(offered = false, listsLanguages = true, hasNormalRecognizer = true))
    }
}
