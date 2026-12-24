package ai.opencode.app

import android.app.UiAutomation
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import android.view.InputDevice
import android.view.MotionEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.Test

/**
 * Somebody without a computer, on a real ARM phone with internet: gets a model, chats with it, and nothing is paired.
 * Real touches on the real app; a picture of each step lands in the app's files. Lines start with "WALK|".
 */
class PhoneModelsWalk {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val screen: UiAutomation = instrumentation.uiAutomation
    private val context = instrumentation.targetContext
    private val pictures = File(context.getExternalFilesDir(null), "walk").apply { mkdirs() }

    private fun say(line: String) {
        Log.i("PhoneWalk", "WALK|$line")
    }

    private fun nodes(): List<AccessibilityNodeInfo> {
        val all = mutableListOf<AccessibilityNodeInfo>()
        fun add(node: AccessibilityNodeInfo?) {
            if (node == null) return
            all += node
            for (index in 0 until node.childCount) add(node.getChild(index))
        }
        add(screen.rootInActiveWindow)
        return all.filter { it.isVisibleToUser }
    }

    private fun AccessibilityNodeInfo.said() = listOfNotNull(text, contentDescription).joinToString(" ")

    private fun find(words: String, exact: Boolean) =
        nodes().filter { node ->
            listOfNotNull(node.text, node.contentDescription).any { if (exact) it.toString() == words else it.contains(words, ignoreCase = true) }
        }.maxByOrNull { it.isClickable }

    private fun wait(words: String, seconds: Int = 30, exact: Boolean = true): AccessibilityNodeInfo {
        val end = SystemClock.uptimeMillis() + seconds * 1_000L
        while (SystemClock.uptimeMillis() < end) {
            find(words, exact)?.let { return it }
            SystemClock.sleep(400)
        }
        shot("missing")
        error("\"$words\" is not on the screen: ${nodes().map { it.said() }.filter { it.isNotBlank() }}")
    }

    private fun touch(x: Float, y: Float, toY: Float = y) {
        val down = SystemClock.uptimeMillis()
        fun event(action: Int, atY: Float) = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, x, atY, 0)
            .also { it.source = InputDevice.SOURCE_TOUCHSCREEN }.let { screen.injectInputEvent(it, true) }
        event(MotionEvent.ACTION_DOWN, y)
        if (toY != y) for (step in 1..20) {
            SystemClock.sleep(15)
            event(MotionEvent.ACTION_MOVE, y + (toY - y) * step / 20)
        }
        event(MotionEvent.ACTION_UP, toY)
        SystemClock.sleep(900)
    }

    private fun press(node: AccessibilityNodeInfo) {
        val box = Rect().also(node::getBoundsInScreen)
        touch(box.exactCenterX(), box.exactCenterY())
    }

    /** Lists are lazy: a row below the fold isn't there until it scrolls in. */
    private fun scrollTo(words: String): AccessibilityNodeInfo {
        val size = context.resources.displayMetrics
        repeat(14) {
            find(words, exact = true)?.let { return it }
            touch(size.widthPixels / 2f, size.heightPixels * 0.7f, size.heightPixels * 0.4f)
        }
        return wait(words, 1)
    }

    private fun shot(name: String) {
        SystemClock.sleep(700)
        screen.takeScreenshot()?.let { picture -> File(pictures, "$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) } }
        say("picture|$name|${nodes().map { it.said() }.filter { it.isNotBlank() }.take(60)}")
    }

    @Test
    fun aModelAnswersWithoutAComputer() {
        context.startActivity(context.packageManager.getLaunchIntentForPackage(context.packageName)!!.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        SystemClock.sleep(6_000)
        shot("0-opening")
        // The opening, its scenes and the choice; the way on says Look around, Later, Skip or Next.
        val ways = listOf("Just look around", "Look around", "Later", "Skip", "Next", "Get Started", "Start", "Continue")
        val end = SystemClock.uptimeMillis() + 90_000
        while (find("Use a model on", exact = false) == null && SystemClock.uptimeMillis() < end) {
            val way = if (find("You", exact = true) != null) find("Chat", exact = true) else ways.firstNotNullOfOrNull { find(it, exact = true) }
            if (way == null) SystemClock.sleep(500) else { say("press|${way.said()}"); press(way) }
        }
        shot("1-without-a-computer")
        press(wait("Use a model on", exact = false))
        wait("Runs well", 40, exact = false)
        shot("2-page")

        press(scrollTo("Download $MODEL"))
        SystemClock.sleep(2_500)
        ways.takeIf { find("Allow", exact = true) != null }?.let { shot("3-asks-for-notices"); press(wait("Allow")) }
        shot("3-downloading")
        val got = SystemClock.uptimeMillis()
        press(wait("Start a Chat", 900).also {
            say("ready after|${(SystemClock.uptimeMillis() - got) / 1000} s")
            shot("4-ready")
        })
        wait("Message", 60, exact = false)
        shot("5-first-chat")

        val box = nodes().first { it.isEditable }
        press(box)
        nodes().first { it.isEditable }.performAction(
            AccessibilityNodeInfo.ACTION_SET_TEXT,
            Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "What is the capital of France? One word.") },
        )
        SystemClock.sleep(800)
        shot("6-asked")
        val asked = SystemClock.uptimeMillis()
        press(wait("Send message"))
        wait("Paris", 240, exact = false)
        say("answered after|${(SystemClock.uptimeMillis() - asked) / 1000} s")
        SystemClock.sleep(2_000)
        shot("7-answer")
    }

    private companion object {
        const val MODEL = "Qwen3.5 0.8B"
    }
}
