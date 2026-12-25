// OpenRho origin: iOS `MakerReading`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import ai.opencode.server.OpenCodeServer
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/** One clip of sound that can be held, sped up and entered anywhere. */
class ReplySound(
    val play: () -> Boolean,
    val pause: () -> Unit,
    val stop: () -> Unit,
    val setRate: (Double) -> Unit,
    /** How much of it was heard, 0 to 1. */
    val share: () -> Double,
    val enter: (Double) -> Unit,
    /** Seconds at normal speed. */
    val length: Double,
)

/**
 * The sound's hold on the phone while a maker reads: audio focus, taken as `SystemReading` takes
 * it, and given back before another voice starts.
 */
class MakerAudio(
    /** True when the reading may sound: false during a call, or when another app has the sound. */
    val hold: () -> Boolean,
    /** Gives it back. */
    val release: () -> Unit,
    /** Android's focus changes, once the reading listens for them. */
    val observe: (onChange: (Int) -> Unit) -> Unit = {},
) {
    companion object {
        /** A reading that never touches the phone's sound, for tests. */
        val none = MakerAudio(hold = { false }, release = {})

        fun live(context: Context = dependency(AppContext)): MakerAudio {
            val audio = context.getSystemService(AudioManager::class.java)
            val attributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
            var listener: ((Int) -> Unit)? = null
            val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(attributes)
                .setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener({ change -> listener?.invoke(change) }, Handler(Looper.getMainLooper()))
                .build()
            return MakerAudio(
                hold = {
                    val inCall = audio.mode == AudioManager.MODE_IN_CALL || audio.mode == AudioManager.MODE_IN_COMMUNICATION
                    !inCall && audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
                },
                release = { audio.abandonAudioFocusRequest(focus) },
                observe = { listener = it },
            )
        }
    }
}

/** A clip of sound for one sentence, and how it ended: whole or not. */
fun interface MakeSound {
    fun make(audio: ByteArray, ended: (Boolean) -> Unit): ReplySound
}

/**
 * A reply read by a maker on the computer, one sentence a call and the next one asked for ahead.
 * What came is kept: a jump back never costs twice. A maker that doesn't answer says so in one
 * sentence, and this phone's own voice reads on. Used on the main thread.
 */
class MakerReading(
    pieces: List<String>,
    private val pick: VoiceMakerPick,
    private val server: OpenCodeServer,
    private var speed: Double,
    private val client: ComputerSpeechClient,
    private val scope: CoroutineScope,
    private val audio: MakerAudio = MakerAudio.none,
    /** How many sentences are asked for before their turn. */
    private val ahead: Int = 1,
    private val makeSound: MakeSound = MakeSound { data, ended -> ClipSound.make(data, ended) },
    private val fallback: (rest: List<String>, speed: Double) -> SpeechClient.Reading,
) {
    private class Sound(val piece: Int, val sound: ReplySound)

    private val place = ListenPlace(pieces)
    private val events = Channel<SpeechClient.Event>(Channel.UNLIMITED)
    private var clips = HashMap<Int, Deferred<Result<VoiceSpeechClip>>>()
    private var sound: Sound? = null
    private var work: Job? = null
    private var ticks: Job? = null

    /** This phone's own voice, once it took over. */
    private var standIn: SpeechClient.Reading? = null

    /** The maker failed while the reading was held. */
    private var failure: Throwable? = null
    private var isHeld = false
    private var wasInterrupted = false
    private var isOver = false
    private var lostAt: Long? = null

    /** The controls hold the reading for as long as somebody has them. */
    fun start(): SpeechClient.Reading {
        audio.observe { change -> focusChanged(change) }
        readOn()
        return SpeechClient.Reading(
            events = events.consumeAsFlow().onCompletion { end() },
            pause = {
                // Held by the person, or by a talk here: only a tap goes on.
                wasInterrupted = false
                pause()
            },
            resume = { resume() },
            move = { seconds -> move(seconds) },
            setSpeed = { faster -> setSpeed(faster) },
        )
    }

    private fun clip(piece: Int): Deferred<Result<VoiceSpeechClip>> = clips.getOrPut(piece) {
        scope.async {
            try {
                Result.success(client.speak(server, VoiceSpeechRequest(maker = pick.maker, model = pick.model, voice = pick.voice, text = place.pieces[piece])))
            } catch (cancellation: CancellationException) {
                Result.failure(cancellation)
            } catch (error: Throwable) {
                Result.failure(error)
            }
        }
    }

    /** Reads the sentence the reading stands at, from its letter. */
    private fun readOn() {
        if (isOver || isHeld || standIn != null) return
        work?.cancel()
        if (place.isOver) {
            events.close()
            return
        }
        val piece = place.piece
        val asked = clip(piece)
        // The maker's own silence, before the listener's patience ends.
        val late = scope.launch {
            var waited: Duration = Duration.ZERO
            while (waited < PATIENCE) {
                delay(TICK)
                if (isHeld) return@launch
                waited += TICK
                events.trySend(SpeechClient.Event.Waiting)
            }
            asked.cancel()
        }
        work = scope.launch {
            try {
                val answer = asked.await()
                if (!isActive || isOver) return@launch
                val clip = answer.getOrNull()
                if (clip == null) {
                    clips.remove(piece)
                    handOver(answer.exceptionOrNull() ?: VoiceSpeechError.Broken)
                } else {
                    sounds(clip, piece)
                }
            } catch (error: Throwable) {
                if (!isActive || isOver) return@launch
                clips.remove(piece)
                handOver(error)
            } finally {
                late.cancel()
            }
        }
    }

    private fun sounds(spoken: VoiceSpeechClip, piece: Int) {
        val made = makeSound.make(spoken.playable) { whole -> ended(piece, whole) }
        sound = Sound(piece, made)
        made.setRate(speed)
        enter()
        if (!isHeld) play()
        for (next in piece + 1..minOf(piece + ahead, place.pieces.lastIndex)) clip(next)
    }

    /** Puts the clip where the reading stands. */
    private fun enter() {
        val current = sound ?: return
        val letters = place.pieces[current.piece].length
        current.sound.enter(if (letters == 0) 0.0 else place.letter.toDouble() / letters)
    }

    private fun play() {
        if (isHeld) return
        val current = sound ?: return
        if (!audio.hold()) {
            events.close(ListenError(ListenNote.AudioBusy))
            return
        }
        if (!current.sound.play()) return handOver(VoiceSpeechError.Broken)
        events.trySend(SpeechClient.Event.Sounding)
        watch()
    }

    private fun watch() {
        ticks?.cancel()
        ticks = scope.launch {
            while (isActive) {
                hear()
                delay(HEAR)
            }
        }
    }

    private fun hear() {
        val current = sound ?: return
        if (current.piece != place.piece) return
        val letters = place.pieces[current.piece].length
        place.reach(current.piece, (letters * current.sound.share().coerceIn(0.0, 1.0)).toInt())
        events.trySend(SpeechClient.Event.Reached(place.progress))
    }

    private fun ended(piece: Int, whole: Boolean) {
        if (isOver) return
        val current = sound ?: return
        if (current.piece != piece) return
        ticks?.cancel()
        sound = null
        if (!whole) return handOver(VoiceSpeechError.Broken)
        place.measure(piece, from = 0, took = (current.sound.length * 1_000).toLong(), speed = 1f)
        place.reach(piece + 1, 0)
        events.trySend(SpeechClient.Event.Reached(place.progress))
        if (!place.isOver) events.trySend(SpeechClient.Event.Waiting)
        readOn()
    }

    /** This phone's own voice reads what is left, and one sentence says why. */
    private fun handOver(error: Throwable) {
        if (isOver || standIn != null) return
        if (isHeld) {
            failure = error
            return
        }
        AppLog.voice.error("Voice maker reading failed: ${error::class.java.simpleName}")
        quiet()
        // Its hold goes first, or the other voice would ask for a focus this reading still has.
        audio.release()
        events.trySend(SpeechClient.Event.Note(VoiceMakerSay.reading(error, pick.makerName)))
        val read = place.progress
        val rest = (place.piece until place.pieces.size).map { place.rest(it) }
        val other = fallback(rest, speed)
        standIn = other
        work = scope.launch {
            try {
                other.events.collect { event ->
                    if (event is SpeechClient.Event.Reached) {
                        events.trySend(SpeechClient.Event.Reached(read + event.progress * (1 - read)))
                    } else {
                        events.trySend(event)
                    }
                }
                events.close()
            } catch (error: Throwable) {
                if (error is CancellationException && !isActive) return@launch
                events.close(error)
            }
        }
    }

    private fun pause() {
        standIn?.let {
            it.pause()
            return
        }
        isHeld = true
        hear()
        ticks?.cancel()
        sound?.sound?.pause()
    }

    private fun resume() {
        standIn?.let {
            it.resume()
            return
        }
        if (isOver) return
        isHeld = false
        wasInterrupted = false
        val failed = failure
        if (failed != null) {
            failure = null
            handOver(failed)
        } else if (sound != null) {
            play()
        } else {
            readOn()
        }
    }

    private fun move(seconds: Int) {
        standIn?.let {
            it.move(seconds)
            return
        }
        if (isOver) return
        hear()
        place.move(seconds, speed.toFloat())
        events.trySend(SpeechClient.Event.Reached(place.progress))
        if (place.isOver) {
            events.close()
            return
        }
        if (place.piece == sound?.piece) {
            enter()
            return
        }
        quiet()
        readOn()
    }

    private fun setSpeed(faster: Float) {
        speed = faster.toDouble()
        standIn?.let {
            it.setSpeed(faster)
            return
        }
        sound?.sound?.setRate(speed)
    }

    /** A phone call or another app takes the sound; it goes on by itself when it comes back. */
    private fun focusChanged(change: Int) {
        if (isOver || standIn != null) return
        if (change == AudioManager.AUDIOFOCUS_GAIN) {
            val lost = lostAt ?: return
            lostAt = null
            if (SystemClock.elapsedRealtime() - lost < SHORT_MS && wasInterrupted) {
                wasInterrupted = false
                resume()
            }
        } else if (change < 0 && lostAt == null) {
            lostAt = SystemClock.elapsedRealtime()
            wasInterrupted = wasInterrupted || !isHeld
            pause()
            events.trySend(SpeechClient.Event.Paused)
        }
    }

    private fun quiet() {
        work?.cancel()
        work = null
        ticks?.cancel()
        ticks = null
        sound?.sound?.stop()
        sound = null
    }

    private fun end() {
        if (isOver) return
        isOver = true
        quiet()
        clips.values.forEach { it.cancel() }
        clips.clear()
        if (standIn == null) audio.release()
    }

    companion object {
        /** A maker that takes longer than this doesn't answer. */
        val PATIENCE: Duration = 20.seconds
        private val TICK: Duration = 5.seconds
        private val HEAR: Duration = 250.milliseconds
        private const val SHORT_MS = 60_000L
    }
}

/** [ReplySound] on the phone's own player, from the clip in memory. */
object ClipSound {
    fun make(data: ByteArray, ended: (Boolean) -> Unit): ReplySound {
        val player = MediaPlayer()
        try {
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            player.setDataSource(InMemorySource(data))
            player.prepare()
        } catch (error: Exception) {
            runCatching { player.release() }
            throw VoiceSpeechError.Broken
        }
        val length = player.duration / 1_000.0
        var started = false
        var paused = false
        var rate = 1.0

        fun applyRate() {
            if (rate == 1.0) return
            runCatching { player.playbackParams = PlaybackParams().setSpeed(rate.toFloat()) }
        }

        player.setOnCompletionListener { ended(true) }
        player.setOnErrorListener { _, _, _ ->
            ended(false)
            true
        }
        return ReplySound(
            play = {
                try {
                    applyRate()
                    player.start()
                    started = true
                    paused = false
                    true
                } catch (_: Exception) {
                    false
                }
            },
            pause = {
                paused = true
                runCatching { player.pause() }
            },
            stop = {
                player.setOnCompletionListener(null)
                player.setOnErrorListener(null)
                runCatching { player.stop() }
                runCatching { player.release() }
            },
            setRate = { faster ->
                rate = faster
                if (started && !paused) applyRate()
            },
            share = { if (length > 0) player.currentPosition / 1_000.0 / length else 0.0 },
            enter = { share -> runCatching { player.seekTo((share.coerceIn(0.0, 1.0) * length * 1_000).toInt()) } },
            length = length,
        )
    }

    private class InMemorySource(private val data: ByteArray) : MediaDataSource() {
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (position >= data.size) return -1
            val count = minOf(size.toLong(), data.size - position).toInt()
            System.arraycopy(data, position.toInt(), buffer, offset, count)
            return count
        }

        override fun getSize(): Long = data.size.toLong()
        override fun close() {}
    }
}
