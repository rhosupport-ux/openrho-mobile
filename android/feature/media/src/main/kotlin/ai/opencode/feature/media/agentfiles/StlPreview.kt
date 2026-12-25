package ai.opencode.feature.media

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.viewinterop.AndroidView
import java.io.File
import java.io.IOException
import java.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * A 3D print file (`.stl`), turning (iOS `StlPreview`): a finger turns it, two come closer. Drawn by
 * `assets/stl/stl-viewer.html`, the same code the desktop draws it with. What it can't draw opens as
 * any other document does ([other]).
 */
@Composable
internal fun StlPreview(file: File, other: @Composable () -> Unit) {
    var failed by remember(file) { mutableStateOf(false) }
    if (failed) other() else StlWebView(file, onFail = { failed = true })
}

@SuppressLint("SetJavaScriptEnabled")
@Composable
private fun StlWebView(file: File, onFail: () -> Unit) {
    val fail by rememberUpdatedState(onFail)
    var ready by remember(file) { mutableStateOf<StlPage?>(null) }
    AndroidView(
        factory = { context ->
            StlPage(context) { message, page ->
                when (message) {
                    StlMessage.Ready -> ready = page
                    StlMessage.Failed -> fail()
                    StlMessage.Shown -> Unit
                }
            }
        },
        modifier = Modifier.fillMaxSize().testTag("agent-file-stl"),
        onRelease = StlPage::close,
    )
    LaunchedEffect(ready) {
        val page = ready ?: return@LaunchedEffect
        val script = StlFile.script(file)
        if (script == null) fail() else page.evaluateJavascript(script, null)
    }
}

internal object StlFile {
    fun canShow(file: File): Boolean = file.extension.equals("stl", ignoreCase = true)

    /** The page takes the file as one text, which costs several times its size in memory for a moment. */
    const val LARGEST = 40L * 1024 * 1024

    /** The file as the page's call takes it, or null when it is too large or gone. */
    suspend fun script(file: File): String? = withContext(Dispatchers.IO) {
        if (file.length() > LARGEST) return@withContext null
        try {
            "window.showStl('${Base64.getEncoder().encodeToString(file.readBytes())}'); true"
        } catch (_: IOException) {
            null
        }
    }
}

/** What the page tells the app. */
internal enum class StlMessage(private val word: String) {
    Ready("ready"), Shown("shown"), Failed("failed");

    companion object {
        fun of(text: String): StlMessage? {
            val message = runCatching { Json.parseToJsonElement(text) as? JsonObject }.getOrNull() ?: return null
            val word = (message["t"] as? JsonPrimitive)?.content
            return entries.firstOrNull { it.word == word }
        }
    }
}

/** The page itself. It reaches no network and no file; the app hands it the one it draws. */
@SuppressLint("SetJavaScriptEnabled", "ViewConstructor")
private class StlPage(context: Context, private val hear: (StlMessage, StlPage) -> Unit) : WebView(context) {
    private val main = Handler(Looper.getMainLooper())
    private var closed = false

    init {
        // Without these the web view measures as its content, and the page's own full height is then nothing.
        layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        settings.javaScriptEnabled = true
        settings.blockNetworkLoads = true
        settings.allowFileAccess = false
        settings.allowContentAccess = false
        setBackgroundColor(Color.TRANSPARENT)
        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                tell(StlMessage.Failed)
                return true
            }
        }
        // The page speaks to its app by this name.
        addJavascriptInterface(Ear(), "ReactNativeWebView")
        val page = context.assets.open("stl/stl-viewer.html").use { it.readBytes().decodeToString() }
        loadDataWithBaseURL(null, page, "text/html", "utf-8", null)
    }

    private inner class Ear {
        /** Called on the web view's own thread. */
        @JavascriptInterface
        fun postMessage(text: String) {
            StlMessage.of(text)?.let { message -> main.post { tell(message) } }
        }
    }

    private fun tell(message: StlMessage) {
        if (!closed) hear(message, this)
    }

    /** Turning the shape is not a swipe to the next file. */
    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        parent?.requestDisallowInterceptTouchEvent(true)
        return super.onTouchEvent(event)
    }

    /** A page holds a drawing context, and a phone has only a few. */
    fun close() {
        closed = true
        destroy()
    }
}
