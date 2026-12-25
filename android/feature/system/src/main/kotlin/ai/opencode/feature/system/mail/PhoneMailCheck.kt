package ai.opencode.feature.system.mail

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.core.strings.localized
import ai.opencode.core.strings.localizedPlural
import ai.opencode.feature.system.R
import ai.opencode.feature.system.SystemAction
import ai.opencode.feature.system.intents.SystemActionActivity
import ai.opencode.feature.system.notifications.SystemNotificationChannels
import ai.opencode.local.ThisPhone
import ai.opencode.local.mail.PhoneMailNews
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException

/** Mail on this phone, Check by Itself: Android starts it about every 15 minutes, less often while the phone lies still. */
class PhoneMailSchedule(val turn: suspend (Boolean) -> Unit) {
    companion object Key : DependencyKey<PhoneMailSchedule> {
        internal const val NAME = "phone-mail-check"

        override val liveValue: PhoneMailSchedule by lazy { PhoneMailSchedule { on -> turn(dependency(AppContext), on) } }
        override val testValue = PhoneMailSchedule {}

        internal fun turn(context: Context, on: Boolean) {
            val manager = WorkManager.getInstance(context)
            if (!on) {
                manager.cancelUniqueWork(NAME)
                return
            }
            val request = PeriodicWorkRequestBuilder<PhoneMailWorker>(15, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build()
            manager.enqueueUniquePeriodicWork(NAME, ExistingPeriodicWorkPolicy.KEEP, request)
        }
    }
}

class PhoneMailWorker(context: Context, parameters: WorkerParameters) : CoroutineWorker(context, parameters) {
    override suspend fun doWork(): Result {
        val book = dependency(ThisPhone).mail
        if (!book.state.value.byItself) {
            PhoneMailSchedule.turn(applicationContext, on = false)
            return Result.success()
        }
        try {
            PhoneMailNotice.show(applicationContext, book.check(seen = false))
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            AppLog.app.error { "Mail check failed: ${error::class.java.simpleName}" }
        }
        return Result.success()
    }
}

/**
 * The phone's own notice of a mail. It shows the sender and the subject as they stand in the mail,
 * never the model's line: a model can add what isn't there.
 */
object PhoneMailNotice {
    data class Words(val title: String, val body: String)

    fun words(news: PhoneMailNews, hidden: Boolean): Words? {
        val matter = news.matter
        return when {
            news.isEmpty -> null
            matter.isEmpty() -> Words(localizedPlural(R.plurals.system_mail_new, news.unsorted, news.unsorted), localized(R.string.system_mail_not_sorted))
            hidden -> Words(localizedPlural(R.plurals.system_mail_needs_you, matter.size, matter.size), "")
            matter.size == 1 -> Words(matter[0].sender, matter[0].subject)
            else -> Words(
                localizedPlural(R.plurals.system_mail_needs_you, matter.size, matter.size),
                matter.take(5).joinToString("\n") { "${it.sender}: ${it.subject}" },
            )
        }
    }

    @SuppressLint("MissingPermission") // Checked: areNotificationsEnabled covers POST_NOTIFICATIONS.
    fun show(context: Context, news: PhoneMailNews) {
        val words = words(news, hidden = shared(SharedKeys.hidesNotificationWords).value) ?: return
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) return
        SystemNotificationChannels.ensure(context)
        val tap = SystemActionActivity.intent(context, SystemAction(destination = SystemAction.Destination.Mail))
        val id = System.currentTimeMillis().hashCode()
        val notification = NotificationCompat.Builder(context, SystemNotificationChannels.MAIL)
            .setSmallIcon(R.drawable.ic_opencode_mark)
            .setContentTitle(words.title)
            .setContentText(words.body.lineSequence().first())
            .setStyle(NotificationCompat.BigTextStyle().bigText(words.body))
            .setCategory(NotificationCompat.CATEGORY_EMAIL)
            // On a locked screen the phone's own setting decides whether the words show.
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(
                PendingIntent.getActivity(
                    context, id, tap.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .setAutoCancel(true)
            .build()
        runCatching { manager.notify(id, notification) }
    }
}
