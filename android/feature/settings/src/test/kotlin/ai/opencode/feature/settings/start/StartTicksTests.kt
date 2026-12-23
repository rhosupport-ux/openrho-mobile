package ai.opencode.feature.settings.start

import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.core.ui.OpenCodeAppTheme
import ai.opencode.feature.settings.HapticsRecorder
import ai.opencode.feature.settings.start.StartFeature.Action
import ai.opencode.feature.settings.start.StartFeature.State
import android.app.Application
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import java.io.File
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** A tick changes only the kept answers: the screen must show it at once, not on the next page. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class StartTicksTests {
    @get:Rule val isolation = TestIsolationRule()

    private val catalog = StartCatalog.read(File("../../../shared/first-start/start.json").inputStream())

    @Test
    fun aTickShowsWhereItWasTapped() = runTest {
        val state = State()
        val store = TestStore(state, StartFeature(), this) { this[HapticsClient] = HapticsRecorder().client }
        val activity = Robolectric.buildActivity(ComponentActivity::class.java).setup().get()
        val view = ComposeView(activity)
        activity.setContentView(view)
        view.setContent { OpenCodeAppTheme { Column { StartJobs(state, catalog) {}; StartHands(state, catalog) {} } } }
        assertEquals(0, chosen(view))

        store.send(Action.JobPicked("teacher"))
        assertEquals(1, chosen(view))
        store.send(Action.HandTapped("Gmail"))
        assertEquals(2, chosen(view))
        store.send(Action.HandTapped("Gmail"))
        assertEquals(1, chosen(view))
        store.finish()
    }

    private fun chosen(view: View): Int {
        shadowOf(Looper.getMainLooper()).idle()
        fun roots(v: View): List<RootForTest> = listOfNotNull(v as? RootForTest) + ((v as? ViewGroup)?.let { g -> (0 until g.childCount).flatMap { roots(g.getChildAt(it)) } } ?: emptyList())
        fun all(n: SemanticsNode): List<SemanticsNode> = listOf(n) + n.children.flatMap(::all)
        return roots(view).flatMap { all(it.semanticsOwner.rootSemanticsNode) }.count { it.config.getOrNull(SemanticsProperties.Selected) == true }
    }
}
