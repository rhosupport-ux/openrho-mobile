// OpenRho origin: new file for OpenRho's universal Listen (spec §13).
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.server.OpenCodeServer
import android.media.AudioAttributes
import android.media.MediaDataSource
import android.media.MediaPlayer
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.min
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext

/** What Listen is doing, at most one reply at a time. */
sealed interface ListenPlayback {
    val replyID: String? get() = null

    data object Idle : ListenPlayback
    data class Loading(override val replyID: String) : ListenPlayback
    data class Playing(override val replyID: String) : ListenPlayback
    data class Paused(override val replyID: String) : ListenPlayback
    data class Failed(override val replyID: String) : ListenPlayback

    /** The server has no speech route: the honest state, never a substituted voice. */
    data class Unavailable(override val replyID: String) : ListenPlayback
}

/** The audio-out seam; the live value is MediaPlayer-backed (device-gated). */
interface ListenPlayer {
    /** Returns when the clip finishes; throws on failure or when stopped early. */
    suspend fun play(audio: SpeechAudio, onStarted: () -> Unit = {})
    fun pause()
    fun resume()
    fun stop()
}

/**
 * Owns Listen for the app: one reply at a time, cached audio by
 * [SpeechCacheKey], predictable stop/switch, and honest unavailable/failed
 * states. The reply's stored text is all it ever reads — it never invokes the
 * coding agent, and a replay of an unchanged message never re-synthesizes.
 */
class ListenController(
    private val speech: SpeechClient,
    private val cache: SpeechCache,
    private val player: ListenPlayer,
    private val scope: CoroutineScope,
) {
    private val lock = Any()
    private var generation = 0
    private var job: Job? = null
    private var pauseRequested = false
    private var startedGeneration: Int? = null
    private var owner: String? = null

    private val _state = MutableStateFlow<ListenPlayback>(ListenPlayback.Idle)
    val state: StateFlow<ListenPlayback> = _state.asStateFlow()

    private fun isCurrent(gen: Int): Boolean = synchronized(lock) { generation == gen }

    private fun setIfCurrent(gen: Int, playback: ListenPlayback) {
        if (isCurrent(gen)) _state.value = playback
    }

    /** The Listen press: play, pause/resume the same reply, or switch to another. */
    fun toggle(replyID: String, texts: List<String>, server: OpenCodeServer, settings: SpeechSettings) {
        when (val current = _state.value) {
            is ListenPlayback.Playing -> if (current.replyID == replyID) {
                pauseRequested = true
                player.pause()
                _state.value = ListenPlayback.Paused(replyID)
            } else {
                start(replyID, texts, server, settings)
            }
            is ListenPlayback.Paused -> if (current.replyID == replyID) {
                pauseRequested = false
                if (startedGeneration != null) {
                    player.resume()
                    _state.value = ListenPlayback.Playing(replyID)
                } else {
                    _state.value = ListenPlayback.Loading(replyID)
                }
            } else {
                start(replyID, texts, server, settings)
            }
            is ListenPlayback.Loading -> if (current.replyID == replyID) {
                pauseRequested = true
                _state.value = ListenPlayback.Paused(replyID)
            } else {
                start(replyID, texts, server, settings)
            }
            // Idle, or a retry after Failed/Unavailable.
            else -> start(replyID, texts, server, settings)
        }
    }

    fun toggleOwned(owner: String, replyID: String, texts: List<String>, server: OpenCodeServer, settings: SpeechSettings) {
        this.owner = owner
        toggle(replyID, texts, server, settings)
    }

    fun stopOwned(owner: String) {
        if (this.owner == owner) stop()
    }

    fun stop() {
        owner = null
        cancel()
        player.stop()
        _state.value = ListenPlayback.Idle
    }

    private fun cancel() {
        job?.cancel()
        job = null
        startedGeneration = null
        pauseRequested = false
        synchronized(lock) { generation += 1 }
    }

    private fun start(replyID: String, texts: List<String>, server: OpenCodeServer, settings: SpeechSettings) {
        cancel()
        val gen = synchronized(lock) { generation }
        _state.value = ListenPlayback.Loading(replyID)
        job = scope.launch {
            try {
                val key = SpeechCacheKey.of(replyID, texts, settings)
                val cached = cache.load(key)
                val audio = if (cached != null) {
                    SpeechAudio(cached, "audio/mpeg")
                } else {
                    when (speech.support(server)) {
                        SpeechSupport.unsupported -> {
                            setIfCurrent(gen, ListenPlayback.Unavailable(replyID))
                            return@launch
                        }
                        else -> {
                            val request = SpeechRequest(
                                text = texts.joinToString("\n\n"),
                                voiceID = settings.voiceID,
                                engineID = settings.engineID,
                                modelID = settings.modelID,
                            )
                            val made = speech.synthesize(server, request)
                            currentCoroutineContext().ensureActive()
                            if (isCurrent(gen)) cache.save(key, made)
                            made
                        }
                    }
                }
                currentCoroutineContext().ensureActive()
                if (!isCurrent(gen)) throw CancellationException()
                try {
                    player.play(audio) {
                        if (!isCurrent(gen)) return@play
                        startedGeneration = gen
                        if (pauseRequested) {
                            player.pause()
                            _state.value = ListenPlayback.Paused(replyID)
                        } else {
                            _state.value = ListenPlayback.Playing(replyID)
                        }
                    }
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    if (!isCurrent(gen)) throw CancellationException()
                    cache.evict(key)
                    setIfCurrent(gen, ListenPlayback.Failed(replyID))
                    return@launch
                }
                setIfCurrent(gen, ListenPlayback.Idle)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                setIfCurrent(gen, ListenPlayback.Failed(replyID))
            }
        }
    }
}

/** The app-wide Listen boundary. */
class ListenClient(
    val state: StateFlow<ListenPlayback>,
    val toggle: (replyID: String, texts: List<String>, server: OpenCodeServer, settings: SpeechSettings) -> Unit,
    val stop: () -> Unit,
    val toggleOwned: ((owner: String, replyID: String, texts: List<String>, server: OpenCodeServer, settings: SpeechSettings) -> Unit)? = null,
    val stopOwned: ((owner: String) -> Unit)? = null,
) {
    companion object Key : DependencyKey<ListenClient> {
        override val liveValue: ListenClient by lazy {
            val controller = ListenController(
                speech = dependency(SpeechClient),
                cache = SpeechCache(),
                player = MediaPlayerListenPlayer,
                scope = CoroutineScope(SupervisorJob() + Dispatchers.Main),
            )
            ListenClient(
                state = controller.state,
                toggle = controller::toggle,
                stop = controller::stop,
                toggleOwned = controller::toggleOwned,
                stopOwned = controller::stopOwned,
            )
        }

        override val testValue: ListenClient = ListenClient(
            state = MutableStateFlow(ListenPlayback.Idle),
            toggle = { _, _, _, _ -> },
            stop = {},
        )
    }
}

/** One process-wide player, as `VoicePreviewAudioPlayer`, with pause/resume. */
private object MediaPlayerListenPlayer : ListenPlayer {
    private var player: MediaPlayer? = null
    private var preparing: MediaPlayer? = null
    private var continuation: kotlinx.coroutines.CancellableContinuation<Unit>? = null

    override suspend fun play(audio: SpeechAudio, onStarted: () -> Unit) = withContext(Dispatchers.Main) {
        stopNow()
        val audioPlayer = MediaPlayer()
        preparing = audioPlayer
        try {
            audioPlayer.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            audioPlayer.setDataSource(ByteArrayMediaSource(audio.bytes))
            withContext(Dispatchers.IO) { audioPlayer.prepare() }
        } catch (_: Exception) {
            if (preparing === audioPlayer) preparing = null
            audioPlayer.release()
            throw SpeechError.Failed(0)
        }
        preparing = null
        player = audioPlayer
        suspendCancellableCoroutine { cont ->
            continuation = cont
            audioPlayer.setOnCompletionListener { finished(it, failed = false) }
            audioPlayer.setOnErrorListener { mp, _, _ ->
                finished(mp, failed = true)
                true
            }
            cont.invokeOnCancellation {
                android.os.Handler(android.os.Looper.getMainLooper()).post { stop(audioPlayer) }
            }
            try {
                audioPlayer.start()
                onStarted()
            } catch (_: Exception) {
                finished(audioPlayer, failed = true)
            }
        }
    }

    override fun pause() {
        player?.let { try { if (it.isPlaying) it.pause() } catch (_: Exception) {} }
    }

    override fun resume() {
        player?.let { try { it.start() } catch (_: Exception) {} }
    }

    override fun stop() {
        preparing?.release()
        preparing = null
        player?.let(::release)
        player = null
        continuation?.let {
            continuation = null
            if (it.isActive) it.resumeWithException(CancellationException())
        }
    }

    private fun stop(mediaPlayer: MediaPlayer) {
        if (preparing === mediaPlayer) {
            preparing = null
            mediaPlayer.release()
        }
        if (player !== mediaPlayer) return
        release(mediaPlayer)
        player = null
        continuation?.let {
            continuation = null
            if (it.isActive) it.resumeWithException(CancellationException())
        }
    }

    private fun release(mediaPlayer: MediaPlayer) {
        try { mediaPlayer.stop() } catch (_: Exception) {}
        mediaPlayer.setOnCompletionListener(null)
        mediaPlayer.setOnErrorListener(null)
        mediaPlayer.release()
    }

    private fun stopNow() = stop()

    private fun finished(mediaPlayer: MediaPlayer, failed: Boolean) {
        if (player !== mediaPlayer) return
        player = null
        mediaPlayer.release()
        continuation?.let {
            continuation = null
            if (!it.isActive) return
            if (failed) it.resumeWithException(SpeechError.Failed(0)) else it.resume(Unit)
        }
    }

    private class ByteArrayMediaSource(private val data: ByteArray) : MediaDataSource() {
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (position >= data.size) return -1
            val count = min(size.toLong(), data.size - position).toInt()
            System.arraycopy(data, position.toInt(), buffer, offset, count)
            return count
        }

        override fun getSize(): Long = data.size.toLong()
        override fun close() {}
    }
}
