package ai.opencode.feature.settings.onboarding

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import android.content.Intent

/** Opens the system share sheet with a link. */
class ShareLinkClient(val share: (url: String) -> Unit = {}) {
    companion object Key : DependencyKey<ShareLinkClient> {
        override val liveValue: ShareLinkClient by lazy {
            val context = dependency(AppContext)
            ShareLinkClient { url ->
                val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url)
                val chooser = Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                runCatching { context.startActivity(chooser) }
                    .onFailure { AppLog.app.error { "Link share failed: ${it::class.java.simpleName}" } }
            }
        }
        override val testValue: ShareLinkClient get() = ShareLinkClient()
    }
}
