package ai.opencode.app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Typeface
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * What the last crash said, with a way to share it. It runs in its own process with plain views: Compose,
 * shaders and the app's start-up are what may have crashed ([CrashReports]).
 */
class CrashReportActivity : Activity() {
    private val report get() = intent.getStringExtra(EXTRA_REPORT).orEmpty()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val space = (16 * resources.displayMetrics.density).toInt()
        fun text(value: String, size: Float) = TextView(this).apply {
            text = value
            textSize = size
            setPadding(0, 0, 0, space)
        }
        val page = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(text(getString(R.string.app_crash_title), 22f).apply { isAccessibilityHeading = true })
            addView(text(getString(R.string.app_crash_message), 16f))
            addView(Button(context).apply { setText(R.string.app_crash_share); setOnClickListener { share() } })
            addView(Button(context).apply { setText(R.string.app_crash_open); setOnClickListener { openApp() } })
            addView(text(report, 12f).apply { typeface = Typeface.MONOSPACE; setTextIsSelectable(true); setPadding(0, space, 0, 0) })
        }
        val scroll = ScrollView(this).apply { addView(page) }
        scroll.setOnApplyWindowInsetsListener { view, insets ->
            val bars = insets.getInsets(android.view.WindowInsets.Type.systemBars() or android.view.WindowInsets.Type.displayCutout())
            view.setPadding(bars.left + space, bars.top + space, bars.right + space, bars.bottom + space)
            insets
        }
        setContentView(scroll)
    }

    internal fun share() {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_SUBJECT, getString(R.string.app_crash_subject))
            .putExtra(Intent.EXTRA_TEXT, report)
        startActivity(Intent.createChooser(send, null))
    }

    internal fun openApp() {
        CrashReports.dismiss(this)
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
    }

    companion object {
        private const val EXTRA_REPORT = "ai.opencode.app.extra.CRASH_REPORT"
        /** Matches `android:process` in the manifest. */
        const val PROCESS_SUFFIX = ":crash"

        fun intent(context: Context, report: String): Intent =
            Intent(context, CrashReportActivity::class.java).putExtra(EXTRA_REPORT, report)
    }
}
