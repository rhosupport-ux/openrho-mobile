package ai.opencode.feature.system.notifications

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.withDependenciesSuspending
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.testing.TestIsolationRule
import android.Manifest
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.keydoor.KeyDoorClient
import kotlinx.coroutines.test.runTest
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.atomic.AtomicInteger

/** OpenRho sends device tokens to no relay it does not run (privacy policy #p-openrho). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class OwnServicesTests {
    @get:Rule val isolation = TestIsolationRule()

    private val server = OpenCodeServer(url = "https://saved.example", username = "kit", password = "test")

    @Test
    fun noUpstreamRelay() {
        assertFalse(SessionNotifications.RELAY_URL, SessionNotifications.RELAY_URL.contains("anomalyco"))
        assertNull(SessionNotifications.RELAY_URL.toHttpUrlOrNull())
    }

    @Test
    fun connectingOrTurningNotificationsOnNeverAsksForAPushToken() = runTest {
        // A Firebase build with permission granted: only the missing relay may stop the token request.
        val app = RuntimeEnvironment.getApplication()
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val asked = AtomicInteger()
        withDependenciesSuspending({ this[AppContext] = app; this[SharedStore] = SharedStore.inMemory() }) {
            val notifications = SessionNotifications(
                tokens = { _, onFailure -> asked.incrementAndGet(); onFailure() },
                pushEnvironment = { SessionNotifications.FCM_ENVIRONMENT },
            )
            assertEquals(NotificationPermission.Enabled, notifications.permissionStatus())
            notifications.register(server)
            notifications.setSetting(server, PushSetting(isOn = true))
        }
        assertEquals("no push token is requested without a relay", 0, asked.get())
    }

    /** One phone, two computers, two ids. */
    @Test
    fun aPhoneThatIsLetInTakesItsWorkedOutID() = runTest {
        val second = OpenCodeServer(url = "https://second.example", username = "kit", password = "test")
        val door = KeyDoorClient.testValue
        withDependenciesSuspending({
            this[AppContext] = RuntimeEnvironment.getApplication()
            this[SharedStore] = SharedStore.inMemory()
            this[KeyDoorClient] = KeyDoorClient(door.meet, door.scan, door.send, door.arrive, pushID = { "id-of-${it.persistenceID}" })
        }) {
            val notifications = SessionNotifications(tokens = { _, onFailure -> onFailure() })
            val one = notifications.currentRef(server, server.persistenceID)
            assertEquals("id-of-${server.persistenceID}", one)
            assertNotEquals(one, notifications.currentRef(second, second.persistenceID))
        }
    }

    @Test
    fun anIDThatWasRegisteredIsKeptUntilTheServerDroppedIt() {
        val callback = SessionNotifications.Callback("https://relay.example/v2/notify/x", java.time.Instant.now(), "t", "fcm")
        val saved = SessionNotifications.Saved(refs = mapOf("kit" to "old"), callbacks = mapOf("kit" to callback)).taking("worked-out", "kit")
        assertEquals("worked-out", saved.refs["kit"])
        assertNull("the relay's address carries the old id", saved.callbacks["kit"])
        assertEquals("kit", saved.server("old"))
        assertEquals("kit", saved.server("worked-out"))
        assertEquals(saved, saved.taking("worked-out", "kit"))
    }
}
