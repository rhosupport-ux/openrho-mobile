package ai.opencode.feature.settings

import ai.opencode.core.sharing.SharedStore
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.core.ui.ThisDevice
import ai.opencode.feature.voice.ComputerSpeechClient
import ai.opencode.feature.voice.ListenController
import ai.opencode.feature.voice.ListenPlayback
import ai.opencode.feature.voice.MakerAudio
import ai.opencode.feature.voice.MakerReading
import ai.opencode.feature.voice.PhoneVoice
import ai.opencode.feature.voice.ReplySound
import ai.opencode.feature.voice.SpeechClient
import ai.opencode.feature.voice.VoiceMaker
import ai.opencode.feature.voice.VoiceMakerChoices
import ai.opencode.feature.voice.VoiceMakerPart
import ai.opencode.feature.voice.VoiceMakerPick
import ai.opencode.feature.voice.VoiceMakerProblem
import ai.opencode.feature.voice.VoiceMakerSample
import ai.opencode.feature.voice.VoiceMakerSay
import ai.opencode.feature.voice.VoiceMakerVoice
import ai.opencode.feature.voice.VoiceMakerWire
import ai.opencode.feature.voice.VoiceMakersAnswer
import ai.opencode.feature.voice.VoiceSpeechError
import ai.opencode.feature.voice.VoicePrice
import ai.opencode.feature.voice.VoiceSpeechClip
import ai.opencode.server.OpenCodeServer
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Settings › Voice › Hears and Speaks: the makers the computer names. */
class VoiceMakerTests {
    @get:Rule val isolation = TestIsolationRule()

    private fun server(port: Int) = OpenCodeServer(url = "http://127.0.0.1:$port", username = "opencode", password = "")

    private val makers = listOf(
        VoiceMaker(id = "openrouter", name = "OpenRouter", ready = true, speaks = true, hears = true, ownAddress = false),
        VoiceMaker(id = "elevenlabs", name = "ElevenLabs", ready = false, speaks = true, hears = true, ownAddress = false),
        VoiceMaker(id = "deepgram", name = "Deepgram", ready = true, speaks = false, hears = true, ownAddress = false),
        VoiceMaker(id = "my-server", name = "My server", ready = true, speaks = true, hears = true, ownAddress = true),
    )

    private val pick = VoiceMakerPick(
        maker = "elevenlabs", makerName = "ElevenLabs", model = "elevenlabs/eleven-v3",
        modelName = "ElevenLabs: Eleven v3", voice = "george", voiceName = "George",
    )

    /**
     * A list with fields and a maker this build doesn't know still reads, and a maker with no id is
     * left out rather than breaking the page.
     */
    @Test fun aListWithUnknownFieldsAndAnUnknownMakerReads() {
        val body = """
            {"data":{"makers":[
              {"id":"openrouter","name":"OpenRouter","ready":true,"speaks":true,"hears":true,"surprise":{"nested":[1,2]}},
              {"id":"future","name":"Future Voice","ready":false,"speaks":true,"hears":false,
               "problem":"quantum_flux","keyUrl":"https://example.com/key","ownAddress":true},
              {"name":"No Id At All","ready":true,"speaks":true,"hears":true},
              {"id":"elevenlabs","name":"ElevenLabs","ready":false,"speaks":true,"hears":true,"problem":"key_refused"}
            ]}}
        """.trimIndent()
        val listed = VoiceMakerWire.makers(body.encodeToByteArray())!!
        assertEquals(listOf("openrouter", "future", "elevenlabs"), listed.map { it.id })
        assertEquals(VoiceMakerProblem.Other("quantum_flux"), listed[1].problem)
        assertNull("A code this build doesn't know says nothing", listed[1].problem?.sentence)
        assertEquals("https://example.com/key", listed[1].keyUrl)
        assertTrue(listed[1].ownAddress)
        assertEquals(VoiceMakerProblem.KeyRefused, listed[2].problem)
        assertFalse("A refused key is never ready", listed[2].isReady)
        assertTrue(listed[0].isReady)
    }

    /** Ready first in the computer's own order, then the ones Add Another holds. */
    @Test fun theListsPutReadyMakersFirstAndOnlyThoseThatDoThePart() {
        val answer = VoiceMakersAnswer.Listed(makers)
        assertEquals(listOf("openrouter", "my-server"), answer.ready(VoiceMakerPart.Speaks).map { it.id })
        assertEquals(listOf("elevenlabs"), answer.needingAKey(VoiceMakerPart.Speaks).map { it.id })
        assertEquals(listOf("openrouter", "deepgram", "my-server"), answer.ready(VoiceMakerPart.Hears).map { it.id })
        assertEquals(listOf("elevenlabs"), answer.needingAKey(VoiceMakerPart.Hears).map { it.id })
        assertTrue(answer.showsMakers)
    }

    /** A computer older than 2.6.0 answers 404: the page shows what it shows today. */
    @Test fun anOlderComputerShowsNothingAboutMakers() {
        val answer = VoiceMakerWire.makersAnswer(404, ByteArray(0))
        assertEquals(VoiceMakersAnswer.NoRoute, answer)
        assertFalse(answer.showsMakers)
        assertTrue(answer.ready(VoiceMakerPart.Speaks).isEmpty())
        assertFalse(VoiceMakerWire.makersAnswer(500, ByteArray(0)).showsMakers)
        // From away an older one refuses what it doesn't know.
        val refused = """{"error":"machine_scope"}""".encodeToByteArray()
        assertEquals(VoiceMakersAnswer.NoRoute, VoiceMakerWire.makersAnswer(403, refused))
        assertEquals(VoiceSpeechError.NeedsUpdate, VoiceMakerWire.error(403, refused))
        var state = VoiceSettingsFeature.State(server = server(4110))
        assertFalse(state.showsVoiceMakers)
        state = state.copy(makersAnswer = answer)
        assertFalse(state.showsVoiceMakers)
        state = state.copy(makersAnswer = VoiceMakersAnswer.Listed(makers))
        assertTrue(state.showsVoiceMakers)
    }

    /** A clip a test ends itself. */
    private class FakeSounds {
        var heard = listOf<String>()
        var rate = 0.0
        var share = 0.0
        var isPlaying = false
        var ended: ((Boolean) -> Unit)? = null

        fun make(audio: ByteArray, ended: (Boolean) -> Unit): ReplySound {
            this.ended = ended
            share = 0.0
            val text = audio.decodeToString()
            return ReplySound(
                play = {
                    heard = heard + text
                    isPlaying = true
                    true
                },
                pause = { isPlaying = false },
                stop = { isPlaying = false },
                setRate = { rate = it },
                share = { share },
                enter = { share = it },
                length = 4.0,
            )
        }
    }

    private fun TestScope.reading(
        pieces: List<String>,
        sounds: FakeSounds,
        asked: Locked<List<String>> = Locked(listOf()),
        failsAt: String? = null,
        fallback: (List<String>, Double) -> SpeechClient.Reading = { _, _ -> throw AssertionError("No stand-in here") },
    ): SpeechClient.Reading {
        val client = ComputerSpeechClient(
            speak = { _, request ->
                asked.update { it + request.text }
                if (request.text == failsAt) throw VoiceSpeechError.Code(VoiceMakerProblem.NoCredit)
                VoiceSpeechClip(request.text.encodeToByteArray(), "mp3", 24_000, 1)
            },
        )
        return MakerReading(
            pieces = pieces,
            pick = pick,
            server = server(4110),
            speed = 1.5,
            client = client,
            scope = backgroundScope,
            audio = MakerAudio(hold = { true }, release = {}),
            makeSound = { audio, ended -> sounds.make(audio, ended) },
            fallback = fallback,
        ).start()
    }

    private suspend fun until(what: String, isTrue: () -> Boolean) {
        repeat(400) {
            if (isTrue()) return
            delay(5)
        }
        assertTrue(what, isTrue())
    }

    /** Every sentence once, in order, at the play bar's speed, and then it is over. */
    @Test fun aMakerReadsTheWholeReplyAndAsksOnceForEachSentence() = runTest {
        val sounds = FakeSounds()
        val asked = Locked(listOf<String>())
        val reading = reading(listOf("One.", "Two."), sounds, asked)
        val over = backgroundScope.launch { reading.events.collect { } }
        until("The first sounds") { sounds.heard == listOf("One.") }
        assertEquals(1.5, sounds.rate, 0.0)
        reading.setSpeed(2f)
        assertEquals("Speed changes in the clip, not at the maker", 2.0, sounds.rate, 0.0)
        sounds.ended?.invoke(true)
        until("The second sounds") { sounds.heard == listOf("One.", "Two.") }
        sounds.ended?.invoke(true)
        over.join()
        assertEquals(listOf("One.", "Two."), asked.value)
    }

    /** Made on the phone, sentences can take longer than they last: three are made ahead. */
    @Test fun theDownloadedVoiceMakesSentencesAhead() = runTest {
        val sounds = FakeSounds()
        val asked = Locked(listOf<String>())
        val client = PhoneVoice.client { text ->
            asked.update { it + text }
            VoiceSpeechClip(text.encodeToByteArray(), "mp3", 24_000, 1)
        }
        val reading = MakerReading(
            pieces = listOf("One.", "Two.", "Three.", "Four.", "Five."), pick = PhoneVoice.pick, server = PhoneVoice.phone, speed = 1.0,
            client = client, scope = backgroundScope, audio = MakerAudio(hold = { true }, release = {}), ahead = PhoneVoice.AHEAD,
            makeSound = { audio, ended -> sounds.make(audio, ended) }, fallback = { _, _ -> throw AssertionError("No stand-in here") },
        ).start()
        val listening = backgroundScope.launch { reading.events.collect { } }
        until("Three more are asked for") { asked.value.size == 4 }
        assertEquals(listOf("One."), sounds.heard)
        listening.cancel()
    }

    @Test fun theDownloadedVoicesSoundIsSixteenBitPCMOfItsOwnRate() {
        val clip = PhoneVoice.clip(floatArrayOf(0f, 1f, -1f, 2f), 24_000)
        assertEquals(VoiceSpeechClip(byteArrayOf(0, 0, -1, 0x7F, 1, -128, -1, 0x7F), "pcm", 24_000, 1), clip)
    }

    /** A held reading goes on where it was, and costs nothing again. */
    @Test fun aHeldReadingGoesOnInTheSameSentence() = runTest {
        val sounds = FakeSounds()
        val asked = Locked(listOf<String>())
        val reading = reading(listOf("One is a longer sentence.", "Two."), sounds, asked)
        val listening = backgroundScope.launch { reading.events.collect { } }
        until("It sounds") { sounds.isPlaying }
        sounds.share = 0.5
        reading.pause()
        assertFalse(sounds.isPlaying)
        reading.resume()
        until("It sounds again") { sounds.isPlaying }
        assertEquals(0.5, sounds.share, 0.0)
        reading.move(-15)
        assertEquals("Back to its start, in the same clip", 0.0, sounds.share, 0.0)
        assertEquals(1, asked.value.count { it.startsWith("One") })
        listening.cancel()
    }

    /** A maker that stops answering is named, this phone reads what is left, and the controls reach that voice. */
    @Test fun aMakerThatFailsSaysSoAndThePhoneReadsOn() = runTest {
        val sounds = FakeSounds()
        val rest = Locked(listOf<String>())
        val pauses = AtomicInteger(0)
        val other = Channel<SpeechClient.Event>(Channel.UNLIMITED)
        val reading = reading(listOf("One.", "Two."), sounds, failsAt = "Two.") { pieces, speed ->
            rest.set(pieces)
            assertEquals(1.5, speed, 0.0)
            SpeechClient.Reading(other.consumeAsFlow(), pause = { pauses.incrementAndGet() }, resume = {})
        }
        val notes = Locked(listOf<String>())
        val parts = Locked(listOf<Float>())
        val over = backgroundScope.launch {
            reading.events.collect { event ->
                if (event is SpeechClient.Event.Note) notes.update { it + event.text }
                if (event is SpeechClient.Event.Reached) parts.update { it + event.progress }
            }
        }
        until("The first sounds") { sounds.heard == listOf("One.") }
        sounds.ended?.invoke(true)
        until("This phone took over") { rest.value == listOf("Two.") }
        reading.pause()
        assertEquals(1, pauses.get())
        other.trySend(SpeechClient.Event.Reached(0.5f))
        other.close()
        over.join()
        assertEquals(
            listOf("ElevenLabs has no credit left. Your ${ThisDevice.name} reads this one."),
            notes.value,
        )
        assertEquals("Half of what was left", 0.75f, parts.value.last(), 0.001f)
    }

    /** The sentence stands for as long as the other voice reads. */
    @Test fun theSentenceStaysWhileThisDeviceReads() = runTest {
        val events = Channel<SpeechClient.Event>(Channel.UNLIMITED)
        val controller = ListenController(
            SpeechClient(read = { _, _, _ -> SpeechClient.Reading(events.consumeAsFlow(), pause = {}, resume = {}) }),
            backgroundScope,
        )
        controller.toggle("screen", "a", listOf("Hello there."))
        events.trySend(SpeechClient.Event.Note("OpenAI didn’t answer."))
        events.trySend(SpeechClient.Event.Sounding)
        runCurrent()
        assertEquals("OpenAI didn’t answer.", (controller.state.value as ListenPlayback.Playing).sentence)
        controller.stop("screen")
    }

    @Test fun eachProblemSaysWhoAndWhatHappensInstead() {
        val device = ThisDevice.name
        assertEquals(
            "OpenAI didn’t accept the key on your computer. Your $device reads this one.",
            VoiceMakerSay.reading(VoiceSpeechError.Code(VoiceMakerProblem.KeyRefused), "OpenAI"),
        )
        assertEquals(
            "Deepgram has no key on your computer. Your $device wrote this down.",
            VoiceMakerSay.dictation(VoiceSpeechError.Code(VoiceMakerProblem.NoKey), "Deepgram"),
        )
        assertEquals("Your computer needs a newer OpenRho.", VoiceMakerSay.why(VoiceSpeechError.NeedsUpdate, "OpenAI"))
    }

    /** The pick is kept for the computer it was made on, and survives a relaunch. */
    @Test fun theChoiceIsKeptPerComputer() = runTest {
        val shared = SettingsTestShared()
        val mine = server(4110)
        val other = server(4111)
        val store = TestStore(VoiceSettingsFeature.State(server = mine), VoiceSettingsFeature(), this) {
            this[SharedStore] = shared.store
        }
        store.exhaustive = false
        val picked = { part: VoiceMakerPart -> store.withDependencies { store.state.makerPick(part) } }
        assertNull(picked(VoiceMakerPart.Speaks))
        store.send(VoiceSettingsFeature.Action.MakerChoiceMade(VoiceMakerPart.Speaks, pick))
        assertEquals(pick, picked(VoiceMakerPart.Speaks))
        assertNull("One part never picks the other", picked(VoiceMakerPart.Hears))
        assertNull(
            "Another computer has its own",
            store.withDependencies { VoiceMakerChoices.pick(VoiceMakerPart.Speaks, on = other) },
        )
        assertEquals(pick, store.withDependencies { VoiceMakerChoices.pick(VoiceMakerPart.Speaks, on = mine) })
        assertEquals("One part never picks the other", null, shared.get(ai.opencode.feature.voice.VoiceSharedKeys.voiceMakersByServer)[mine.persistenceID]?.hears)

        store.send(VoiceSettingsFeature.Action.MakerChoiceCleared(VoiceMakerPart.Speaks))
        assertNull(picked(VoiceMakerPart.Speaks))
        store.skipInFlightEffects()
    }

    /** A second tap stops the sample; the first one plays it. */
    @Test fun aSecondTapStopsTheSample() = runTest {
        val shared = SettingsTestShared()
        val stopped = AtomicInteger(0)
        val store = TestStore(VoiceSettingsFeature.State(server = server(4110)), VoiceSettingsFeature(), this) {
            this[SharedStore] = shared.store
            this[ComputerSpeechClient] = ComputerSpeechClient(
                speak = { _, _ -> VoiceSpeechClip(byteArrayOf(1, 2, 3), "mp3", 24_000, 1) },
                play = { awaitCancellation() },
                stop = { stopped.incrementAndGet() },
            )
        }
        store.exhaustive = false
        val key = VoiceMakerSample.key("elevenlabs", "elevenlabs/eleven-v3", "george")
        val voice = VoiceMakerVoice(id = "george", name = "George")
        store.send(VoiceSettingsFeature.Action.MakerSampleTapped(makers[1], "elevenlabs/eleven-v3", voice))
        assertEquals(key, store.state.previewingMakerVoice)
        store.send(VoiceSettingsFeature.Action.MakerSampleTapped(makers[1], "elevenlabs/eleven-v3", voice))
        assertEquals("The same voice's second tap stops it", null, store.state.previewingMakerVoice)
        runCurrent()
        assertTrue(stopped.get() >= 1)
        store.skipInFlightEffects()
    }

    /**
     * The answer's own format counts: one maker sends 44,100, and the player gets a WAV header of
     * that rate.
     */
    @Test fun theAnswerSaysHowItsSoundComes() {
        val pcm = """
            data: {"type":"speech.start","format":"pcm","sampleRate":44100,"channels":1}
            data: {"type":"speech.audio.delta","audio":"AAAA"}
            data: {"type":"speech.audio.delta","audio":"AAAA"}
            data: {"type":"speech.audio.done"}
        """.trimIndent()
        val clip = VoiceMakerWire.clip(pcm.encodeToByteArray()).getOrThrow()
        assertEquals("pcm", clip.format)
        assertEquals(44_100, clip.sampleRate)
        assertEquals(1, clip.channels)
        val wav = clip.playable
        assertEquals(44 + 6, wav.size)
        assertEquals("RIFF", wav.copyOfRange(0, 4).decodeToString())
        val rate = (wav[24].toInt() and 0xff) or ((wav[25].toInt() and 0xff) shl 8) or
            ((wav[26].toInt() and 0xff) shl 16) or ((wav[27].toInt() and 0xff) shl 24)
        assertEquals("The header carries the maker's own rate", 44_100, rate)

        val mp3 = """
            data: {"type":"speech.start","format":"mp3","sampleRate":24000,"channels":1}
            data: {"type":"speech.audio.delta","audio":"AAAA"}
            data: {"type":"speech.audio.done"}
        """.trimIndent()
        val sound = VoiceMakerWire.clip(mp3.encodeToByteArray()).getOrThrow()
        assertArrayEquals("MP3 plays as it came", byteArrayOf(0, 0, 0), sound.playable)
    }

    /** A stream the relay ended quietly is a failure, never silence. */
    @Test fun aStreamWithoutItsDoneLineIsNotWhole() {
        val cut = """
            data: {"type":"speech.start","format":"mp3","sampleRate":24000,"channels":1}
            data: {"type":"speech.audio.delta","audio":"AAAA"}
        """.trimIndent()
        assertEquals(
            Result.failure<VoiceSpeechClip>(VoiceSpeechError.Broken),
            VoiceMakerWire.clip(cut.encodeToByteArray()),
        )
        val refused = """
            data: {"type":"error","code":"no_credit","message":"ElevenLabs says your credit is used up."}
        """.trimIndent()
        assertEquals(
            Result.failure<VoiceSpeechClip>(VoiceSpeechError.Code(VoiceMakerProblem.NoCredit)),
            VoiceMakerWire.clip(refused.encodeToByteArray()),
        )
    }

    /** Models and voices come from the maker's own list, prices as it gives them. */
    @Test fun modelsAndVoicesReadAsTheMakerGivesThem() {
        val models = """
            {"data":{"readAt":1798055100000,"speech":[
              {"id":"elevenlabs/eleven-v3","name":"ElevenLabs: Eleven v3","price":{"usd":80,"per":"million characters"},
               "voices":21,"maxCharacters":5000,"instructions":false},
              {"id":"openai/tts-1","name":"OpenAI: TTS-1","voices":9}
            ],"transcription":[
              {"id":"inworld/inworld-stt-1.5","name":"Inworld: STT-1.5","price":{"usd":0.1,"per":"hour"}}
            ]}}
        """.trimIndent()
        val list = VoiceMakerWire.models(models.encodeToByteArray())!!
        assertEquals(listOf("elevenlabs/eleven-v3", "openai/tts-1"), list.speech.map { it.id })
        assertEquals("$80 a million characters", list.speech[0].price?.text("ElevenLabs"))
        assertNull(list.speech[1].price)
        assertEquals("Price: see OpenAI", VoicePrice(usd = null, per = null).text("OpenAI"))
        assertEquals("$2.50 an hour", VoicePrice(usd = 2.5, per = "hour").text("x"))
        assertEquals("$0.0043 an hour", VoicePrice(usd = 0.0043, per = "hour").text("x"))
        assertEquals(
            "$0.60 in, $12 out a million tokens",
            VoicePrice(usd = 0.6, per = "million tokens", usdOut = 12.0).text("x"),
        )
        assertEquals("Free", VoicePrice(usd = 0.0, per = "hour").text("Deepgram"))
        assertEquals("21 voices", list.speech[0].voicesNote)
        assertEquals("9 voices", list.speech[1].voicesNote)
        assertEquals("$0.10 an hour", list.transcription[0].price?.text("Inworld"))
        assertTrue(list.readAt != null)

        val voices = """
            {"data":{"voices":[
              {"id":"JBFqnCBsd6RMkjVDRZzb","name":"George","about":"British, narration","language":"en","sample":"https://x/1.mp3"},
              {"id":"onwK4e9ZLuTAKqWW03F9","name":"Daniel","language":"en"}
            ]}}
        """.trimIndent()
        val spoken = VoiceMakerWire.voices(voices.encodeToByteArray())!!
        assertEquals(listOf("George", "Daniel"), spoken.map { it.name })
        assertEquals("British, narration · en", spoken[0].detail)
        assertEquals("https://x/1.mp3", spoken[0].sample)
        assertNull(spoken[1].sample)
    }

    /** Ids reach the computer as they are, escaped once. */
    @Test fun anIdIsEscapedOnce() {
        val url = server(4110).endpoint(VoiceMakerWire.voicesPath("my-server"), listOf("model" to "a/b-1"))
        assertEquals("/api/experimental/voice/makers/my-server/voices", url?.encodedPath)
        assertEquals("a/b-1", url?.queryParameter("model"))
    }

    /** A free recording is played as it is: the maker is never asked to speak. */
    @Test fun aFreeRecordingCostsNothing() = runTest {
        val shared = SettingsTestShared()
        val played = Locked<String?>(null)
        val spoke = AtomicInteger(0)
        val store = TestStore(VoiceSettingsFeature.State(server = server(4110)), VoiceSettingsFeature(), this) {
            this[SharedStore] = shared.store
            this[ComputerSpeechClient] = ComputerSpeechClient(
                speak = { _, _ ->
                    spoke.incrementAndGet()
                    throw VoiceSpeechError.Broken
                },
                sample = { address ->
                    played.set(address)
                    VoiceSpeechClip(byteArrayOf(1), "", 0, 1)
                },
            )
        }
        store.exhaustive = false
        val voice = VoiceMakerVoice(id = "g", name = "George", sample = "https://example.com/g.mp3")
        store.send(VoiceSettingsFeature.Action.MakerSampleTapped(makers[1], "m", voice))
        store.receive(VoiceSettingsFeature.Action.MakerSampleFinished)
        assertEquals("https://example.com/g.mp3", played.value)
        assertNull(store.state.previewingMakerVoice)
        assertEquals(0, spoke.get())
        store.finish()
    }

    @Test
    fun `only our own maker's voices wear a face`() {
        assertNotNull(voiceFace("rhobear", "june"))
        assertNull(voiceFace("openai", "michael"))
        assertNull(voiceFace("rhobear", "marius"))
    }
}
