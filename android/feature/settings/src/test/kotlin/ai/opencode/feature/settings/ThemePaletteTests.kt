package ai.opencode.feature.settings

import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.sharing.ThinkingView
import ai.opencode.core.sharing.TranscriptVerbosity
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.core.ui.AppTheme
import ai.opencode.core.ui.AppearanceColorScheme
import ai.opencode.core.ui.ThemeSharedKeys
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.rhobear.RhobearAccount
import ai.opencode.server.rhobear.RhobearAccountClient
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Home's `.settings(…)` actions are [HomeSettingsFeature]'s here, so that reducer is driven. */
class ThemePaletteTests {
    @get:Rule val isolation = TestIsolationRule()

    @Test fun appearanceSettingsActionsPersistViaSharedAndPlaySelectionHaptic() = runTest {
        val recordedHaptics = HapticsRecorder()
        val shared = SettingsTestShared()
        val server = OpenCodeServer(url = "http://localhost:9", username = "", password = "")
        val store = TestStore(HomeSettingsFeature.State(server = server), HomeSettingsFeature(), this) {
            this[SharedStore] = shared.store
            this[HapticsClient] = recordedHaptics.client
        }
        shared.set(ThemeSharedKeys.appTheme, AppTheme.System)
        shared.set(ThemeSharedKeys.appearanceColorScheme, AppearanceColorScheme.System)
        shared.set(SharedKeys.returnKeySends, true)

        store.send(HomeSettingsFeature.Action.AppThemeChanged(AppTheme.TokyoNight))
        assertEquals(AppTheme.TokyoNight, shared.get(ThemeSharedKeys.appTheme))
        assertEquals(listOf("selection"), recordedHaptics.value)

        // Sending the same theme is a quiet no-op.
        store.send(HomeSettingsFeature.Action.AppThemeChanged(AppTheme.TokyoNight))
        assertEquals(listOf("selection"), recordedHaptics.value)

        store.send(HomeSettingsFeature.Action.AppearanceColorSchemeChanged(AppearanceColorScheme.Dark))
        assertEquals(AppearanceColorScheme.Dark, shared.get(ThemeSharedKeys.appearanceColorScheme))
        assertEquals(listOf("selection", "selection"), recordedHaptics.value)

        // Sending the same mode is a quiet no-op.
        store.send(HomeSettingsFeature.Action.AppearanceColorSchemeChanged(AppearanceColorScheme.Dark))
        assertEquals(listOf("selection", "selection"), recordedHaptics.value)

        store.send(HomeSettingsFeature.Action.ReturnKeySendsChanged(false))
        assertFalse(shared.get(SharedKeys.returnKeySends))
        store.send(HomeSettingsFeature.Action.ReturnKeySendsChanged(false))
        assertFalse(shared.get(SharedKeys.returnKeySends))
        store.send(HomeSettingsFeature.Action.ReturnKeySendsChanged(true))
        assertTrue(shared.get(SharedKeys.returnKeySends))

        assertEquals(ThinkingView.Folded, shared.get(SharedKeys.thinkingView))
        store.send(HomeSettingsFeature.Action.ThinkingViewChanged(ThinkingView.Open))
        assertEquals(ThinkingView.Open, shared.get(SharedKeys.thinkingView))
        assertFalse("signed out, there is no account to tell", shared.get(SharedKeys.thinkingViewUnsent))

        assertEquals(TranscriptVerbosity.Medium, shared.get(SharedKeys.transcriptVerbosity))
        store.send(HomeSettingsFeature.Action.TranscriptVerbosityChanged(TranscriptVerbosity.High))
        assertEquals(TranscriptVerbosity.High, shared.get(SharedKeys.transcriptVerbosity))
        store.finish()
    }

    /** Picked while signed out, on an account that never chose: the phone's pick becomes the account's. */
    @Test fun aChoiceMadeSignedOutReachesAnAccountThatNeverChose() = runTest {
        val shared = SettingsTestShared()
        val account = RhobearAccount("token")
        val store = TestStore(HomeSettingsFeature.State(server = OpenCodeServer(url = "http://localhost:9", username = "", password = "")), HomeSettingsFeature(), this) {
            this[SharedStore] = shared.store
            this[RhobearAccountClient] = RhobearAccountClient(baseURL = "http://127.0.0.1:1")
        }
        store.exhaustive = false
        shared.set(SharedKeys.thinkingView, ThinkingView.Open)
        shared.set(ServerSharedKeys.rhobearAccount, account)
        store.send(HomeSettingsFeature.Action.ThinkingSynced(account, sent = null, view = null))
        assertTrue(shared.get(SharedKeys.thinkingViewUnsent))
        store.send(HomeSettingsFeature.Action.ThinkingSynced(account, sent = ThinkingView.Open, view = ThinkingView.Open))
        assertFalse(shared.get(SharedKeys.thinkingViewUnsent))

        store.send(HomeSettingsFeature.Action.ThinkingSynced(account, sent = null, view = ThinkingView.Hidden))
        assertEquals("the account's choice wins over one already told", ThinkingView.Hidden, shared.get(SharedKeys.thinkingView))
        store.send(HomeSettingsFeature.Action.ThinkingSynced(RhobearAccount("another"), sent = null, view = ThinkingView.Open))
        assertEquals("an answer for an account that has gone changes nothing", ThinkingView.Hidden, shared.get(SharedKeys.thinkingView))
    }

    @Test fun themesMatchingFindsAThemeByNameOrId() {
        assertEquals(AppTheme.entries, themesMatching(" "))
        assertEquals(listOf(AppTheme.Gruvbox), themesMatching("GRUV"))
        assertEquals(listOf(AppTheme.RosePine), themesMatching("rose"))
        assertEquals(listOf(AppTheme.TokyoNight), themesMatching("tokyonight"))
        assertEquals(emptyList<AppTheme>(), themesMatching("no such theme"))
    }
}
