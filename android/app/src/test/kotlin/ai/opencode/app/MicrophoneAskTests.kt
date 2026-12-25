package ai.opencode.app

import ai.opencode.feature.system.notifications.NotificationPermission
import ai.opencode.feature.system.notifications.NotificationPermissionClient
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The first call or dictation asks for the microphone, then for the notice shown while it runs. */
class MicrophoneAskTests {
    private val asked = mutableListOf<String>()

    private suspend fun ask(granted: Boolean, notifications: NotificationPermission): Boolean = askForMicrophone(
        NotificationPermissionClient(
            status = { notifications },
            request = { asked += "notifications"; NotificationPermission.Disabled },
            openSettings = {},
        ),
    ) { asked += "microphone"; granted }

    @Test fun theFirstAskIsForTheMicrophoneThenNotifications() = runTest {
        assertTrue("A no to notifications never stops the recording", ask(granted = true, NotificationPermission.NotDetermined))
        assertEquals(listOf("microphone", "notifications"), asked)
    }

    @Test fun aRefusedMicrophoneAsksNothingMore() = runTest {
        assertFalse(ask(granted = false, NotificationPermission.NotDetermined))
        assertEquals(listOf("microphone"), asked)
    }

    @Test fun notificationsAreAskedForOnlyOnce() = runTest {
        ask(granted = true, NotificationPermission.Disabled)
        ask(granted = true, NotificationPermission.Enabled)
        assertEquals(listOf("microphone", "microphone"), asked)
    }
}
