package ai.opencode.core.ui

import ai.opencode.core.motion.Confetti
import ai.opencode.core.motion.SuccessTimeline
import android.app.Application
import android.graphics.Bitmap
import androidx.compose.runtime.BroadcastFrameClock
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import java.io.File
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SuccessMomentTests {
    private val clock = BroadcastFrameClock()
    private var checks = 0
    private var finishes = 0
    private val run = SuccessRun(Celebration.Big, 5, onChecked = { checks++ }, onFinished = { finishes++ })

    /** [seconds] of frames and of the clock behind them. */
    private fun TestScope.pass(seconds: Double) = repeat((seconds * 50).toInt()) {
        advanceTimeBy(20)
        clock.sendFrame(testScheduler.currentTime * 1_000_000)
        runCurrent()
    }

    private fun TestScope.play(state: SuccessState, isVisible: Boolean = true, reduceMotion: Boolean = false) =
        launch(clock) { run.run(state, isVisible, reduceMotion) }.also { runCurrent() }

    @Test
    fun aProvenConnectionTapsOnceCelebratesAndLeavesOnce() = runTest {
        play(SuccessState.Connecting("Connecting", 0, 1))
        pass(1.0)
        run.finish()
        assertEquals("a tap while it connects ends nothing", 0, finishes)
        assertNull(run.confetti)
        play(SuccessState.Connected("Connected to Studio"))
        pass(1.0)
        assertEquals(1, checks)
        assertNotNull(run.confetti)
        assertEquals("the check stays", 0, finishes)
        pass(1.5)
        assertEquals(1, finishes)
        run.finish()
        assertEquals("a late tap doesn't leave twice", 1, finishes)
    }

    @Test
    fun aTapAfterTheSuccessLeavesAtOnceAlsoWithReducedMotion() = runTest {
        val job = play(SuccessState.Connected("Connected"), reduceMotion = true)
        pass(0.1)
        assertEquals(1, checks)
        assertNull("no confetti", run.confetti)
        run.finish()
        assertEquals(1, finishes)
        job.cancel()
    }

    @Test
    fun nothingPlaysWhileNobodyCanSeeIt() = runTest {
        play(SuccessState.Connected("Connected"), isVisible = false)
        pass(5.0)
        assertFalse(run.hasSucceeded)
        assertEquals(0, checks + finishes)
        play(SuccessState.Connected("Connected"))
        pass(1.0)
        assertEquals(1, checks)
        assertEquals(0, finishes)
        pass(1.5)
        assertEquals(1, finishes)
    }

    @Test
    fun aFailureNeverChecksOrLeaves() = runTest {
        play(SuccessState.Connecting("Connecting", 1, 3))
        pass(0.5)
        play(SuccessState.Failed("Couldn't reach Studio"))
        pass(5.0)
        assertEquals(0, checks + finishes)
        assertNull(run.confetti)
    }

    /** Eight moments side by side, for a look: core/build/success-moment.png. */
    @Test
    fun drawsTheCircleTheCheckAndTheConfetti() {
        val colors = listOf(Color(0xFF7C5CFF), Color(0xFFF2A33A), Color(0xFF3FAE6B), Color(0xFF3B82F6), Color(0xFFE05A8A))
        val timeline = SuccessTimeline(0.0)
        val moments = listOf(0.0, 0.5, 1.0, 1.15, 1.35, 1.6, 2.0, 2.6)
        val cell = Size(260f, 480f)
        val image = ImageBitmap((cell.width * moments.size).toInt(), (cell.height * 2).toInt())
        val fall = Confetti.fall(5, 7)
        val burst = Confetti.burst(5, 7)
        var ink = 0
        CanvasDrawScope().draw(Density(2f), LayoutDirection.Ltr, Canvas(image), Size(image.width.toFloat(), image.height.toFloat())) {
            drawRect(Color.White)
            moments.forEachIndexed { index, at ->
                if (at == 0.0) timeline.step(0, 2, at)
                if (at == 0.5) timeline.step(1, 2, at)
                if (at == 1.0) timeline.succeed(at)
                val time = at - (timeline.checkedAt ?: at)
                for (row in 0..1) translate(index * cell.width, row * cell.height) {
                    val mark = Size(140f, 140f)
                    translate((cell.width - mark.width) / 2, (cell.height - mark.height) / 2) {
                        CanvasDrawScope().draw(this, LayoutDirection.Ltr, drawContext.canvas, mark) {
                            mark(timeline.frame(at), Color(0xFFE5E5EA), colors[0])
                        }
                    }
                    val middle = Offset(cell.width / 2, cell.height / 2)
                    if (timeline.checkedAt != null && time >= 0) {
                        if (row == 0) confetti(fall, time, colors, cell, middle) else confetti(burst, time, colors, Size(420f, 420f), middle)
                    }
                }
            }
        }
        val bitmap = image.asAndroidBitmap()
        for (x in 0 until bitmap.width step 4) for (y in 0 until bitmap.height step 4) if (bitmap.getPixel(x, y) != -1) ink++
        assertTrue("something is drawn", ink > 2_000)
        File("build").mkdirs()
        File("build/success-moment.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }
}
