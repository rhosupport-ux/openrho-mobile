package ai.opencode.phone

import ai.opencode.core.log.AppLog
import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PersistableBundle
import androidx.annotation.RequiresApi
import androidx.annotation.VisibleForTesting
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json

/**
 * Keeps a load running when the app is left: the user-initiated data transfer job on Android 14 and later,
 * the dataSync service on Android 13. One download at a time, one notification.
 *
 * The library's own files are the truth. After a kill, a stop or a time limit nothing is lost: the pieces
 * stay on disk, the state reads as Paused, and the load goes on when the app opens or the system starts the
 * job again. A sign-in secret is only handed over in this process, never written into the job's extras.
 */
object ModelDownloads {
    const val NOTIFICATION_ID: Int = 0x5048
    const val ACTION_PAUSE: String = "ai.opencode.phone.action.PAUSE_DOWNLOAD"
    internal const val ACTION_START: String = "ai.opencode.phone.action.START_DOWNLOAD"
    internal const val JOB_ID: Int = 0x5048
    internal const val CHANNEL_ID: String = "phone-model-downloads"
    internal const val EXTRA_CARD: String = "card"
    internal const val EXTRA_ALLOWS_CELLULAR: String = "allowsCellular"

    private val lock = Any()
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private var running: Download? = null
    private var command: Command? = null
    private val now = MutableStateFlow<String?>(null)

    /** The `sha256` of the model being fetched, from [start] until it is ready, failed or paused. Null when none is. */
    val downloading: StateFlow<String?> = now.asStateFlow()

    @VisibleForTesting
    internal var sessionFactory: (Context) -> PhoneLibrarySession = { context ->
        PhoneLibraryLiveSession(context, PhoneLibraryFiles.folder(context))
    }

    @VisibleForTesting
    internal var whoFactory: (Context) -> String = { it.packageName }

    /** Smaller only in tests. */
    @VisibleForTesting
    internal var pieceBytes: Long = PhoneLibrary.defaultPieceBytes

    /**
     * Starts, or continues, a model's download in the background. Call it while the app is visible.
     *
     * Pass the app's own [library] when there is one, so a page watching it sees the progress and the pause.
     * Without it the job or service makes its own library over the same folder.
     */
    fun start(
        context: Context,
        card: PhoneModelCard,
        allowsCellular: Boolean = false,
        token: String? = null,
        library: PhoneLibrary? = null,
    ) {
        stop(context, clearCommand = false)
        synchronized(lock) { command = Command(card, allowsCellular, token, library) }
        now.value = card.sha256
        val scheduled = Build.VERSION.SDK_INT >= 34 && scheduleJob(context, card, allowsCellular)
        if (!scheduled && !startService(context, card, allowsCellular)) now.compareAndSet(card.sha256, null)
    }

    /** Stops the download and keeps its pieces. The state reads as Paused. */
    fun pause(context: Context, onDone: (() -> Unit)? = null) {
        synchronized(lock) { command = null }
        stop(context, clearCommand = true, onDone = onDone)
    }

    internal fun isRunning(): Boolean = synchronized(lock) { running?.isFinished == false }

    @VisibleForTesting
    internal fun reset(context: Context) {
        stop(context, clearCommand = true)
        synchronized(lock) {
            running = null
            command = null
        }
        sessionFactory = { context -> PhoneLibraryLiveSession(context, PhoneLibraryFiles.folder(context)) }
        whoFactory = { it.packageName }
        pieceBytes = PhoneLibrary.defaultPieceBytes
    }

    private fun stop(context: Context, clearCommand: Boolean, onDone: (() -> Unit)? = null) {
        if (clearCommand) synchronized(lock) { command = null }
        val current = synchronized(lock) { running.also { running = null } }
        cancelJobAndService(context)
        if (current == null) {
            // Asked for, and Android hadn't begun it yet.
            if (clearCommand) now.value = null
            onDone?.invoke()
            return
        }
        current.stopping = true
        CoroutineScope(Dispatchers.IO).launch {
            try {
                runCatching { current.library.pause(current.card) }
                current.finish()
            } finally {
                onDone?.invoke()
            }
        }
    }

    private fun cancelJobAndService(context: Context) {
        context.getSystemService(JobScheduler::class.java)?.cancel(JOB_ID)
        context.stopService(Intent(context, ModelDownloadService::class.java))
    }

    /** The card as the job and the service carry it: one JSON string, files and all. */
    internal fun cardJson(card: PhoneModelCard): String = json.encodeToString(PhoneModelCard.serializer(), card)

    internal fun command(cardJson: String?, allowsCellular: Boolean): Command? {
        synchronized(lock) { command }?.let { return it }
        val text = cardJson ?: return null
        val card = runCatching { json.decodeFromString(PhoneModelCard.serializer(), text) }.getOrNull() ?: return null
        return Command(card, allowsCellular, token = null, library = null)
    }

    internal fun run(
        context: Context,
        command: Command,
        notify: (PhoneModelState) -> Unit,
        finished: () -> Unit,
    ) {
        val folder = PhoneLibraryFiles.folder(context)
        val owned = command.library == null
        val library = command.library
            ?: PhoneLibrary(folder, sessionFactory(context), pieceBytes = pieceBytes, who = whoFactory(context))
        val download = Download(
            card = command.card,
            library = library,
            owned = owned,
            scope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
            finished = {
                // One that was stopped for another, or paused and asked for again, no longer speaks for it.
                val latest = synchronized(lock) { this.command.let { it == null || it === command } }
                if (latest) now.value = null
                finished()
            },
        )
        synchronized(lock) { running = download }
        download.scope.launch {
            library.states().collect { updates ->
                updates.firstOrNull { it.card.sha256.equals(command.card.sha256, ignoreCase = true) }
                    ?.let { notify(it.state) }
            }
        }
        download.scope.launch {
            try {
                library.load(command.card, allowsCellular = command.allowsCellular, token = command.token)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Throwable) {
                // The library's state already says what happened.
            } finally {
                if (!download.stopping) download.finish()
            }
        }
    }

    // MARK: - The notification

    internal fun notification(context: Context, card: PhoneModelCard, state: PhoneModelState): Notification {
        ensureChannel(context)
        val percent = percentOf(state)
        val text = when (state) {
            is PhoneModelState.Loading -> context.getString(R.string.phone_download_progress, percent)
            is PhoneModelState.Paused -> context.getString(R.string.phone_download_paused, percent)
            PhoneModelState.Checking -> context.getString(R.string.phone_download_checking)
            PhoneModelState.Ready -> context.getString(R.string.phone_download_ready)
            is PhoneModelState.Failed -> context.getString(R.string.phone_download_failed)
            PhoneModelState.None -> context.getString(R.string.phone_download_waiting)
        }
        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(card.name)
            .setContentText(text)
            .setOnlyAlertOnce(true)
            .setOngoing(state is PhoneModelState.Loading || state is PhoneModelState.Checking || state is PhoneModelState.Paused)
        when (state) {
            is PhoneModelState.Loading -> builder
                .setProgress(100, percent, false)
                .addAction(0, context.getString(R.string.phone_download_pause), pauseIntent(context))
            is PhoneModelState.Paused -> builder.setProgress(100, percent, false)
            PhoneModelState.Checking -> builder.setProgress(0, 0, true)
            else -> Unit
        }
        launchIntent(context)?.let { builder.setContentIntent(it) }
        return builder.build()
    }

    internal fun show(context: Context, notification: Notification) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            return
        }
        NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
    }

    internal fun percentOf(state: PhoneModelState): Int = when (state) {
        is PhoneModelState.Loading -> percent(state.done, state.of)
        is PhoneModelState.Paused -> percent(state.done, state.of)
        PhoneModelState.Ready -> 100
        else -> 0
    }

    private fun percent(done: Long, of: Long): Int =
        if (of <= 0) 0 else ((done.toDouble() / of.toDouble()) * 100).toInt().coerceIn(0, 100)

    private fun ensureChannel(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            context.getString(R.string.phone_download_channel),
            NotificationManager.IMPORTANCE_LOW,
        )
        manager.createNotificationChannel(channel)
    }

    private fun pauseIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context,
        0,
        Intent(context, ModelDownloadsReceiver::class.java).setAction(ACTION_PAUSE),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun launchIntent(context: Context): PendingIntent? {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return null
        return PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    // MARK: - The job and the service

    @RequiresApi(34)
    private fun scheduleJob(context: Context, card: PhoneModelCard, allowsCellular: Boolean): Boolean {
        val scheduler = context.getSystemService(JobScheduler::class.java) ?: return false
        val extras = PersistableBundle().apply {
            putString(EXTRA_CARD, cardJson(card))
            putBoolean(EXTRA_ALLOWS_CELLULAR, allowsCellular)
        }
        val info = JobInfo.Builder(JOB_ID, ComponentName(context, ModelDownloadJobService::class.java))
            .setUserInitiated(true)
            .setRequiredNetworkType(if (allowsCellular) JobInfo.NETWORK_TYPE_ANY else JobInfo.NETWORK_TYPE_UNMETERED)
            .setEstimatedNetworkBytes(card.bytes, 0L)
            .setExtras(extras)
            .build()
        return try {
            scheduler.schedule(info) == JobScheduler.RESULT_SUCCESS
        } catch (error: Exception) {
            AppLog.app.notice { "Model download job refused: ${error::class.simpleName}" }
            false
        }
    }

    /** False when Android refuses it, as it does while the app isn't on screen. */
    private fun startService(context: Context, card: PhoneModelCard, allowsCellular: Boolean): Boolean {
        val intent = Intent(context, ModelDownloadService::class.java)
            .setAction(ACTION_START)
            .putExtra(EXTRA_CARD, cardJson(card))
            .putExtra(EXTRA_ALLOWS_CELLULAR, allowsCellular)
        return try {
            ContextCompat.startForegroundService(context, intent)
            true
        } catch (error: Exception) {
            AppLog.app.notice { "Model download service refused: ${error::class.simpleName}" }
            false
        }
    }

    internal data class Command(
        val card: PhoneModelCard,
        val allowsCellular: Boolean,
        val token: String?,
        val library: PhoneLibrary?,
    )

    private class Download(
        val card: PhoneModelCard,
        val library: PhoneLibrary,
        private val owned: Boolean,
        val scope: CoroutineScope,
        private val finished: () -> Unit,
    ) {
        @Volatile
        var stopping: Boolean = false
        private val done = AtomicBoolean(false)

        val isFinished: Boolean get() = done.get()

        fun finish() {
            if (!done.compareAndSet(false, true)) return
            scope.cancel()
            if (owned) library.close()
            finished()
        }
    }
}

/** Android 14 and later: a user-initiated data transfer job, which has no time limit. */
@RequiresApi(34)
class ModelDownloadJobService : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val extras: PersistableBundle? = params.extras
        val command = ModelDownloads.command(
            extras?.getString(ModelDownloads.EXTRA_CARD),
            extras?.getBoolean(ModelDownloads.EXTRA_ALLOWS_CELLULAR, false) ?: false,
        ) ?: return false
        setNotification(
            params,
            ModelDownloads.NOTIFICATION_ID,
            ModelDownloads.notification(this, command.card, PhoneModelState.Loading(0, command.card.bytes)),
            JOB_END_NOTIFICATION_POLICY_REMOVE,
        )
        ModelDownloads.run(
            context = this,
            command = command,
            notify = { state ->
                setNotification(
                    params,
                    ModelDownloads.NOTIFICATION_ID,
                    ModelDownloads.notification(this, command.card, state),
                    JOB_END_NOTIFICATION_POLICY_REMOVE,
                )
            },
            finished = { jobFinished(params, false) },
        )
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        ModelDownloads.pause(this)
        return false
    }
}

/** Android 13: a dataSync service, which has no time limit there. */
class ModelDownloadService : Service() {
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ModelDownloads.ACTION_PAUSE) {
            stopSelf(startId)
            ModelDownloads.pause(this)
            return START_NOT_STICKY
        }
        val command = ModelDownloads.command(
            intent?.getStringExtra(ModelDownloads.EXTRA_CARD),
            intent?.getBooleanExtra(ModelDownloads.EXTRA_ALLOWS_CELLULAR, false) ?: false,
        )
        if (command == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        val initial = ModelDownloads.notification(this, command.card, PhoneModelState.Loading(0, command.card.bytes))
        ServiceCompat.startForeground(
            this,
            ModelDownloads.NOTIFICATION_ID,
            initial,
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
        )
        ModelDownloads.run(
            context = this,
            command = command,
            notify = { state -> ModelDownloads.show(this, ModelDownloads.notification(this, command.card, state)) },
            finished = { stopSelf() },
        )
        return START_NOT_STICKY
    }

    /** Android 15's time limit: the app has seconds to stop. */
    @RequiresApi(35)
    override fun onTimeout(startId: Int) {
        stopSelf(startId)
        ModelDownloads.pause(this)
    }

    /** Android 14's short-service time limit. */
    @RequiresApi(34)
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf(startId)
        ModelDownloads.pause(this)
    }

    override fun onDestroy() {
        if (ModelDownloads.isRunning()) ModelDownloads.pause(this)
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}

/** The notification's Pause button. */
class ModelDownloadsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ModelDownloads.ACTION_PAUSE) return
        val pending = goAsync()
        ModelDownloads.pause(context) { pending.finish() }
    }
}
