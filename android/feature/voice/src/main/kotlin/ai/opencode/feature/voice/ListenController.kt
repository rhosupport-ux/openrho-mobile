// OpenRho origin: iOS `ListenController`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import ai.opencode.core.sharing.shared
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What Listen is doing, at most one reply at a time. */
sealed interface ListenPlayback {
    val replyID: String? get() = null
    /** What to say beside the reply's button. */
    val note: ListenNote? get() = null

    /** A maker's own sentence, for as long as this phone's voice reads in its place. */
    val sentence: String? get() = null

    data object Idle : ListenPlayback
    data class Loading(
        override val replyID: String,
        override val note: ListenNote? = null,
        override val sentence: String? = null,
    ) : ListenPlayback
    data class Playing(
        override val replyID: String,
        override val note: ListenNote? = null,
        override val sentence: String? = null,
    ) : ListenPlayback
    data class Paused(override val replyID: String) : ListenPlayback
    data class Failed(override val replyID: String, override val note: ListenNote) : ListenPlayback
}

/**
 * The one place a reply is read aloud. One reply at a time: a new tap stops the old. Listen never
 * touches the coding session: no delegation, no message, no agent. Used on the main thread.
 */
class ListenController(
    private val speech: SpeechClient,
    private val scope: CoroutineScope,
    private val picked: () -> String? = { null },
    private val speed: () -> Float = { 1f },
) {
    private val playback = MutableStateFlow<ListenPlayback>(ListenPlayback.Idle)
    val state: StateFlow<ListenPlayback> = playback.asStateFlow()
    private val read = MutableStateFlow(0f)

    /** How much of the reply has been read, 0 to 1. Apart from [state]: it moves with every word. */
    val progress: StateFlow<Float> = read.asStateFlow()

    private var owner: String? = null
    /** Reads in place of the person's [pick] after that one made no sound. */
    private class StandIn(val pick: String?, val voice: String?)
    private var standIn: StandIn? = null
    private var reading: SpeechClient.Reading? = null
    private var hearing: Job? = null
    private var silence: Job? = null
    private var hasSounded = false
    /** Why this phone's own voice reads in place of the picked maker, for as long as it does. */
    private var standInNote: String? = null

    /** The Listen press on [owner]'s screen: read, hold or go on with the same reply, or read another. */
    fun toggle(owner: String, replyID: String, texts: List<String>) {
        this.owner = owner
        val current = playback.value
        if (current.replyID != replyID) return start(replyID, texts)
        when (current) {
            is ListenPlayback.Playing -> {
                reading?.pause?.invoke()
                hold(replyID)
            }
            is ListenPlayback.Paused -> {
                playback.value = ListenPlayback.Playing(replyID)
                watchSilence(replyID)
                reading?.resume?.invoke()
            }
            // Tapping while it prepares stops it.
            is ListenPlayback.Loading -> stop()
            is ListenPlayback.Failed, ListenPlayback.Idle -> start(replyID, texts)
        }
    }

    /** Dictation or a talk starts: the reading waits at its word, and only a tap goes on. */
    fun pause() {
        val replyID = playback.value.replyID ?: return
        val reading = reading ?: return
        reading.pause()
        hold(replyID)
    }

    /** The play bar's jumps: about so many seconds on, or back. */
    fun move(seconds: Int) {
        reading?.move?.invoke(seconds)
        soundsAgain()
    }

    /** The play bar's speed, as the person just chose it. */
    fun setSpeed(speed: Float) {
        reading?.setSpeed?.invoke(speed)
        soundsAgain()
    }

    /** The voice starts anew from its new place: watched like any other silence. */
    private fun soundsAgain() {
        (playback.value as? ListenPlayback.Playing)?.let { watchSilence(it.replyID) }
    }

    /** [owner]'s screen is gone; a reading another screen started since goes on. */
    fun stop(owner: String) {
        if (this.owner == owner) stop()
    }

    private fun stop() {
        end()
        playback.value = ListenPlayback.Idle
    }

    private fun end() {
        hearing?.cancel()
        silence?.cancel()
        reading = null
        hasSounded = false
        standInNote = null
    }

    private fun hold(replyID: String) {
        silence?.cancel()
        playback.value = ListenPlayback.Paused(replyID)
    }

    private fun start(replyID: String, texts: List<String>) {
        end()
        val pieces = ListenText.pieces(ListenText.spoken(texts.joinToString("\n\n")))
        if (pieces.isEmpty()) {
            playback.value = ListenPlayback.Idle
            return
        }
        val pick = picked()
        val spare = standIn?.takeIf { it.pick == pick }
        val voice = if (spare == null) pick else spare.voice
        AppLog.voice.notice("Listen: ${pieces.size} sentences, ${pieces.sumOf(String::length)} characters, ${if (spare != null) "spare" else if (pick == null) "own" else "picked"} voice")
        playback.value = ListenPlayback.Loading(replyID)
        val began = TimeSource.Monotonic.markNow()
        read.value = 0f
        val reading = speech.read(pieces, voice, speed())
        this.reading = reading
        watchSilence(replyID)
        // Undispatched: the voice stops with the collection, so the collection must have begun.
        hearing = scope.launch(start = CoroutineStart.UNDISPATCHED) {
            try {
                reading.events.collect { event ->
                    when (event) {
                        SpeechClient.Event.Sounding -> {
                            if (!hasSounded) AppLog.voice.notice("Listen sounds after ${began.elapsedNow().inWholeMilliseconds} ms")
                            hasSounded = true
                            silence?.cancel()
                            playback.value = if (speech.isSilenced()) {
                                ListenPlayback.Playing(replyID, ListenNote.VolumeDown)
                            } else {
                                ListenPlayback.Playing(replyID, sentence = standInNote)
                            }
                        }
                        SpeechClient.Event.Waiting -> watchSilence(replyID)
                        SpeechClient.Event.Paused -> hold(replyID)
                        is SpeechClient.Event.Reached -> read.value = event.progress
                        is SpeechClient.Event.Note -> standInNote = event.text
                    }
                }
            } catch (error: ListenError) {
                return@launch fail(replyID, error.note)
            }
            if (!hasSounded) return@launch fail(replyID, ListenNote.NoSound)
            AppLog.voice.notice("Listen finished after ${began.elapsedNow().inWholeSeconds} s")
            stop()
        }
    }

    /** A tap never waits on silence: runs until the next sound, or a pause. */
    private fun watchSilence(replyID: String) {
        silence?.cancel()
        silence = scope.launch {
            delay(QUIET)
            playback.value = when (playback.value) {
                is ListenPlayback.Playing -> ListenPlayback.Playing(replyID, ListenNote.GettingReady)
                else -> ListenPlayback.Loading(replyID, ListenNote.GettingReady)
            }
            delay(PATIENCE - QUIET)
            fail(replyID, ListenNote.NoSound)
        }
    }

    private fun fail(replyID: String, note: ListenNote) {
        AppLog.voice.error("Listen failed: $note, ${if (hasSounded) "midway" else "before any sound"}")
        playback.value = ListenPlayback.Failed(replyID, note)
        end()
        if (note != ListenNote.NoSound) return
        val pick = picked()
        if (standIn?.pick == pick && standIn != null) standIn = null else scope.launch { standIn = StandIn(pick, speech.another(pick)) }
    }

    companion object {
        /** No sound for this long says what is going on; for [PATIENCE], the reading stops and says why. */
        val QUIET: Duration = 1500.milliseconds
        val PATIENCE: Duration = 10.seconds
    }
}

/** The app-wide Listen boundary. */
class ListenClient(
    val state: StateFlow<ListenPlayback>,
    val toggle: suspend (owner: String, replyID: String, texts: List<String>) -> Unit,
    val stop: suspend (owner: String) -> Unit,
    val progress: StateFlow<Float> = MutableStateFlow(0f),
    val move: suspend (seconds: Int) -> Unit = {},
    val setSpeed: suspend (Float) -> Unit = {},
) {
    companion object Key : DependencyKey<ListenClient> {
        override val liveValue: ListenClient by lazy {
            val main = Dispatchers.Main.immediate
            val scope = CoroutineScope(SupervisorJob() + main)
            val controller = ListenController(
                dependency(SpeechClient),
                scope,
                picked = { shared(VoiceSharedKeys.listenVoice).value },
                speed = { shared(VoiceSharedKeys.listenSpeed).value },
            )
            dependency(AudioSessionOwner).onHolderActivating { scope.launch { controller.pause() } }
            ListenClient(
                state = controller.state,
                toggle = { owner, replyID, texts -> withContext(main) { controller.toggle(owner, replyID, texts) } },
                stop = { owner -> withContext(main) { controller.stop(owner) } },
                progress = controller.progress,
                move = { seconds -> withContext(main) { controller.move(seconds) } },
                setSpeed = { speed -> withContext(main) { controller.setSpeed(speed) } },
            )
        }

        override val testValue: ListenClient =
            ListenClient(state = MutableStateFlow(ListenPlayback.Idle), toggle = { _, _, _ -> }, stop = {})
    }
}
