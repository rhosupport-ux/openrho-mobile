import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Settings › Voice › Hears and Speaks: the makers the computer names.
@MainActor
@Suite(.serialized)
struct VoiceMakerTests {
  private func server(_ port: Int) -> OpenCodeServer {
    OpenCodeServer(url: "http://127.0.0.1:\(port)", username: "opencode", password: "")
  }

  private var makers: [VoiceMaker] {
    [
      VoiceMaker(id: "openrouter", name: "OpenRouter", ready: true, speaks: true, hears: true, ownAddress: false),
      VoiceMaker(id: "elevenlabs", name: "ElevenLabs", ready: false, speaks: true, hears: true, ownAddress: false),
      VoiceMaker(id: "deepgram", name: "Deepgram", ready: true, speaks: false, hears: true, ownAddress: false),
      VoiceMaker(id: "my-server", name: "My server", ready: true, speaks: true, hears: true, ownAddress: true),
    ]
  }

  private var pick: VoiceMakerPick {
    VoiceMakerPick(
      maker: "elevenlabs", makerName: "ElevenLabs", model: "elevenlabs/eleven-v3",
      modelName: "ElevenLabs: Eleven v3", voice: "george", voiceName: "George"
    )
  }

  /// A list with fields and a maker this build doesn't know still reads, and a
  /// maker with no id is left out rather than breaking the page.
  @Test func aListWithUnknownFieldsAndAnUnknownMakerReads() throws {
    let body = """
    {"data":{"makers":[
      {"id":"openrouter","name":"OpenRouter","ready":true,"speaks":true,"hears":true,"surprise":{"nested":[1,2]}},
      {"id":"future","name":"Future Voice","ready":false,"speaks":true,"hears":false,
       "problem":"quantum_flux","keyUrl":"https://example.com/key","ownAddress":true},
      {"name":"No Id At All","ready":true,"speaks":true,"hears":true},
      {"id":"elevenlabs","name":"ElevenLabs","ready":false,"speaks":true,"hears":true,"problem":"key_refused"}
    ]}}
    """
    let makers = try #require(VoiceMakerWire.makers(Data(body.utf8)))
    #expect(makers.map(\.id) == ["openrouter", "future", "elevenlabs"])
    #expect(makers[1].problem == .other("quantum_flux"))
    #expect(makers[1].problem?.sentence == nil, "A code this build doesn't know says nothing")
    #expect(makers[1].keyUrl == "https://example.com/key")
    #expect(makers[1].ownAddress)
    #expect(makers[2].problem == .keyRefused)
    #expect(!makers[2].isReady, "A refused key is never ready")
    #expect(makers[0].isReady)
  }

  /// Ready first in the computer's own order, then the ones Add Another holds.
  @Test func theListsPutReadyMakersFirstAndOnlyThoseThatDoThePart() {
    let answer = VoiceMakersAnswer.listed(makers)
    #expect(answer.ready(.speaks).map(\.id) == ["openrouter", "my-server"])
    #expect(answer.needingAKey(.speaks).map(\.id) == ["elevenlabs"])
    #expect(answer.ready(.hears).map(\.id) == ["openrouter", "deepgram", "my-server"])
    #expect(answer.needingAKey(.hears).map(\.id) == ["elevenlabs"])
    #expect(answer.showsMakers)
  }

  /// A computer older than 2.6.0 answers 404: the page shows what it shows today.
  @Test func anOlderComputerShowsNothingAboutMakers() {
    let answer = VoiceMakerWire.makersAnswer(statusCode: 404, data: Data())
    #expect(answer == .noRoute)
    #expect(!answer.showsMakers)
    #expect(answer.ready(.speaks).isEmpty)
    #expect(!VoiceMakerWire.makersAnswer(statusCode: 500, data: Data()).showsMakers)
    // From away an older one refuses what it doesn't know.
    let refused = Data(#"{"error":"machine_scope"}"#.utf8)
    #expect(VoiceMakerWire.makersAnswer(statusCode: 403, data: refused) == .noRoute)
    #expect(VoiceMakerWire.error(statusCode: 403, data: refused) == .needsUpdate)
    #expect(VoiceMakerWire.error(statusCode: 403, data: Data(#"{"code":"key_refused"}"#.utf8)) == .code(.keyRefused))
    var state = VoiceSettingsFeature.State(server: server(4110))
    #expect(!state.showsVoiceMakers)
    state.makersAnswer = answer
    #expect(!state.showsVoiceMakers)
    state.makersAnswer = .listed(makers)
    #expect(state.showsVoiceMakers)
  }

  /// A clip a test ends itself.
  @MainActor private final class FakeSounds {
    nonisolated deinit {}
    var heard: [String] = []
    var rate = 0.0
    var share = 0.0
    var isPlaying = false
    var ended: (@MainActor (Bool) -> Void)?

    func make(_ audio: Data, _ ended: @escaping @MainActor (Bool) -> Void) -> ReplySound {
      self.ended = ended
      share = 0
      let text = String(decoding: audio, as: UTF8.self)
      return ReplySound(
        play: { self.heard.append(text); self.isPlaying = true; return true },
        pause: { self.isPlaying = false },
        stop: { self.isPlaying = false },
        setRate: { self.rate = $0 },
        share: { self.share },
        enter: { self.share = $0 },
        length: 4
      )
    }
  }

  private func reading(
    _ pieces: [String], sounds: FakeSounds, asked: LockIsolated<[String]> = LockIsolated([]),
    failsAt: String? = nil, fallback: @escaping MakerReading.Fallback = { _, _ in Issue.record("No stand-in here"); return .init(events: .init { $0.finish() }, pause: {}, resume: {}) }
  ) -> SpeechClient.Reading {
    var client = ComputerSpeechClient.testValue
    client.speak = { _, request in
      asked.withValue { $0.append(request.text) }
      if request.text == failsAt { throw VoiceSpeechError.code(.noCredit) }
      return VoiceSpeechClip(audio: Data(request.text.utf8), format: "mp3", sampleRate: 24_000, channels: 1)
    }
    return MakerReading(
      pieces: pieces, pick: pick, server: server(4110), speed: 1.5, client: client,
      makeSound: { sounds.make($0, $1) }, fallback: fallback
    ).start()
  }

  private func until(_ what: String, _ isTrue: () -> Bool) async {
    for _ in 0 ..< 400 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
    #expect(isTrue(), "\(what)")
  }

  /// The downloaded voice reads through the same player, made on the phone; no computer is asked.
  @Test func theDownloadedVoiceReadsOnThePhone() async throws {
    let sounds = FakeSounds(), asked = LockIsolated<[String]>([])
    let client = PhoneVoice.client { text in
      asked.withValue { $0.append(text) }
      return VoiceSpeechClip(audio: Data(text.utf8), format: "mp3", sampleRate: 24_000, channels: 1)
    }
    let reading = SpeechClient.onPhone(
      ["One.", "Two."], voice: PhoneVoice.id, speed: 1.25, client: client, makeSound: { sounds.make($0, $1) }
    )
    let over = Task { for try await _ in reading.events {} }
    await until("The first sounds") { sounds.heard == ["One."] }
    #expect(sounds.rate == 1.25)
    sounds.ended?(true)
    await until("The second sounds") { sounds.heard == ["One.", "Two."] }
    sounds.ended?(true)
    try await over.value
    #expect(asked.value == ["One.", "Two."])
  }

  @Test func theDownloadedVoicesSoundIsSixteenBitPCMOfItsOwnRate() {
    let clip = PhoneVoice.clip([0, 1, -1, 2], sampleRate: 24_000)
    #expect(clip.format == "pcm" && clip.sampleRate == 24_000 && clip.channels == 1)
    #expect(clip.audio == Data([0, 0, 0xFF, 0x7F, 0x01, 0x80, 0xFF, 0x7F]))
    #expect(ListenVoice(id: PhoneVoice.id, name: PhoneVoice.name, language: "en", isDownloaded: true).detail() == "Downloaded · reads English")
  }

  /// Every sentence once, in order, at the play bar's speed, and then it is over.
  @Test func aMakerReadsTheWholeReplyAndAsksOnceForEachSentence() async throws {
    let sounds = FakeSounds(), asked = LockIsolated<[String]>([])
    let reading = reading(["One.", "Two."], sounds: sounds, asked: asked)
    let over = Task { for try await _ in reading.events {} }
    await until("The first sounds") { sounds.heard == ["One."] }
    #expect(sounds.rate == 1.5)
    reading.setSpeed(2)
    #expect(sounds.rate == 2, "Speed changes in the clip, not at the maker")
    sounds.ended?(true)
    await until("The second sounds") { sounds.heard == ["One.", "Two."] }
    sounds.ended?(true)
    try await over.value
    #expect(asked.value == ["One.", "Two."])
  }

  /// A held reading goes on where it was, and costs nothing again.
  @Test func aHeldReadingGoesOnInTheSameSentence() async {
    let sounds = FakeSounds(), asked = LockIsolated<[String]>([])
    let reading = reading(["One is a longer sentence.", "Two."], sounds: sounds, asked: asked)
    let listening = Task { for try await _ in reading.events {} }
    await until("It sounds") { sounds.isPlaying }
    sounds.share = 0.5
    reading.pause()
    #expect(!sounds.isPlaying)
    reading.resume()
    await until("It sounds again") { sounds.isPlaying }
    #expect(sounds.share == 0.5)
    reading.move(-15)
    #expect(sounds.share == 0, "Back to its start, in the same clip")
    #expect(asked.value.filter { $0.hasPrefix("One") }.count == 1)
    listening.cancel()
  }

  /// Dictation or a talk pauses a maker's reading too; a tap goes on in the same clip.
  @Test func aCallPausesAMakersReadingAndATapGoesOn() async throws {
    let sounds = FakeSounds(), asked = LockIsolated<[String]>([]), owner = AudioSessionOwner()
    let reading = withDependencies {
      $0.audioSessionOwner = owner
      $0.mediaPlaybackAudio = MediaPlaybackAudio(activate: { _ in }, deactivate: {})
    } operation: {
      self.reading(["One is a longer sentence.", "Two."], sounds: sounds, asked: asked)
    }
    let isPaused = LockIsolated(false)
    let listening = Task {
      for try await event in reading.events where event == .paused { isPaused.setValue(true) }
    }
    await until("It sounds") { sounds.isPlaying }
    sounds.share = 0.5
    let ended = LockIsolated(false)
    let call = owner.holder(deactivate: { ended.setValue(true) })
    try call.activate {}
    await until("It waits") { !sounds.isPlaying && isPaused.value }
    call.release()
    #expect(ended.value, "The paused reading doesn’t keep the call’s audio session")
    #expect(sounds.heard.count == 1)
    reading.resume()
    await until("It sounds again") { sounds.isPlaying }
    #expect(sounds.share == 0.5)
    #expect(asked.value.filter { $0.hasPrefix("One") }.count == 1)
    listening.cancel()
  }

  /// A maker that stops answering is named, this device reads what is left,
  /// and the controls reach that voice.
  @Test func aMakerThatFailsSaysSoAndThePhoneReadsOn() async throws {
    let sounds = FakeSounds(), rest = LockIsolated<[String]>([]), pauses = LockIsolated(0)
    let (events, other) = AsyncThrowingStream<SpeechClient.Event, any Error>.makeStream()
    let reading = reading(["One.", "Two."], sounds: sounds, failsAt: "Two.") { pieces, speed in
      rest.setValue(pieces)
      #expect(speed == 1.5)
      return .init(events: events, pause: { pauses.withValue { $0 += 1 } }, resume: {})
    }
    let notes = LockIsolated<[String]>([]), parts = LockIsolated<[Double]>([])
    let over = Task {
      for try await event in reading.events {
        if case let .note(text) = event { notes.withValue { $0.append(text) } }
        if case let .reached(part) = event { parts.withValue { $0.append(part) } }
      }
    }
    await until("The first sounds") { sounds.heard == ["One."] }
    sounds.ended?(true)
    await until("This device took over") { rest.value == ["Two."] }
    reading.pause()
    #expect(pauses.value == 1)
    other.yield(.reached(0.5))
    other.finish()
    try await over.value
    #expect(notes.value == ["ElevenLabs has no credit left. Your \(ThisDevice.name) reads this one."])
    #expect(parts.value.last == 0.75, "Half of what was left")
  }

  /// The sentence stands for as long as the other voice reads.
  @Test func theSentenceStaysWhileThisDeviceReads() async {
    let (events, voice) = AsyncThrowingStream<SpeechClient.Event, any Error>.makeStream()
    let controller = ListenController(speech: SpeechClient(read: { _, _, _ in .init(events: events, pause: {}, resume: {}) }))
    controller.toggle(entryID: "a", text: "Hello there.")
    voice.yield(.note("OpenAI didn’t answer."))
    voice.yield(.sounding)
    await until("It sounds") { controller.phase(for: "a") == .playing }
    #expect(controller.note(for: "a") == "OpenAI didn’t answer.")
    controller.stop()
  }

  @Test func eachProblemSaysWhoAndWhatHappensInstead() {
    let device = ThisDevice.name
    #expect(VoiceMakerSay.reading(VoiceSpeechError.code(.keyRefused), maker: "OpenAI")
      == "OpenAI didn’t accept the key on your computer. Your \(device) reads this one.")
    #expect(VoiceMakerSay.dictation(VoiceSpeechError.code(.noKey), maker: "Deepgram")
      == "Deepgram has no key on your computer. Your \(device) wrote this down.")
    #expect(VoiceMakerSay.why(VoiceSpeechError.needsUpdate, maker: "OpenAI") == "Your computer needs a newer OpenRho.")
  }

  /// The pick is kept for the computer it was made on, and survives a relaunch.
  @Test func theChoiceIsKeptPerComputer() async {
    let mine = server(4110)
    let other = server(4111)
    @Shared(.voiceMakersByServer) var picks: [String: VoiceMakerPicks]
    let before = picks
    defer { $picks.withLock { $0 = before } }

    let state = VoiceSettingsFeature.State(server: mine)
    let store = TestStore(initialState: state) { VoiceSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    #expect(store.state.makerPick(.speaks) == nil)
    await store.send(.makerChoiceMade(part: .speaks, pick))
    #expect(store.state.makerPick(.speaks) == pick)
    #expect(store.state.makerPick(.hears) == nil, "One part never picks the other")
    #expect(VoiceMakerChoices.pick(.speaks, on: other) == nil, "Another computer has its own")
    #expect(VoiceMakerChoices.pick(.speaks, on: mine) == pick)
    #expect(VoiceMakerPicks(speaks: pick).hears == nil, "One part never picks the other")

    await store.send(.makerChoiceCleared(.speaks))
    #expect(store.state.makerPick(.speaks) == nil)
    await store.skipInFlightEffects(strict: false)
  }

  /// A second tap stops the sample; the first one plays it.
  @Test func aSecondTapStopsTheSample() async {
    let voice = VoiceMakerVoice(id: "george", name: "George")
    let key = VoiceMakerSample.key(maker: "elevenlabs", model: "elevenlabs/eleven-v3", voice: "george")
    let state = VoiceSettingsFeature.State(server: server(4110))
    let store = TestStore(initialState: state) {
      VoiceSettingsFeature()
    } withDependencies: {
      $0.computerSpeech.speak = { _, _ in
        VoiceSpeechClip(audio: Data([1, 2, 3]), format: "mp3", sampleRate: 24_000, channels: 1)
      }
      $0.computerSpeech.play = { _ in _ = try await Task.never() }
      $0.computerSpeech.stop = {}
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.makerSampleTapped(maker: makers[1], model: "elevenlabs/eleven-v3", voice: voice))
    #expect(store.state.previewingMakerVoice == key)
    await store.send(.makerSampleTapped(maker: makers[1], model: "elevenlabs/eleven-v3", voice: voice))
    #expect(store.state.previewingMakerVoice == nil, "The same voice's second tap stops it")
    await store.skipInFlightEffects(strict: false)
  }

  /// The answer's own format counts: one maker sends 44,100, and the player
  /// gets a WAV header of that rate.
  @Test func theAnswerSaysHowItsSoundComes() throws {
    let pcm = """
    data: {"type":"speech.start","format":"pcm","sampleRate":44100,"channels":1}
    data: {"type":"speech.audio.delta","audio":"AAAA"}
    data: {"type":"speech.audio.delta","audio":"AAAA"}
    data: {"type":"speech.audio.done"}
    """
    let clip = try VoiceMakerWire.clip(Data(pcm.utf8)).get()
    #expect(clip.format == "pcm")
    #expect(clip.sampleRate == 44_100)
    #expect(clip.channels == 1)
    let wav = clip.playable
    #expect(wav.count == 44 + 6)
    #expect(wav.prefix(4) == Data("RIFF".utf8))
    let rate = wav[24..<28].reversed().reduce(0) { ($0 << 8) | Int($1) }
    #expect(rate == 44_100, "The header carries the maker's own rate")

    let mp3 = """
    data: {"type":"speech.start","format":"mp3","sampleRate":24000,"channels":1}
    data: {"type":"speech.audio.delta","audio":"AAAA"}
    data: {"type":"speech.audio.done"}
    """
    let sound = try VoiceMakerWire.clip(Data(mp3.utf8)).get()
    #expect(sound.playable == Data([0, 0, 0]), "MP3 plays as it came")
  }

  /// A stream the relay ended quietly is a failure, never silence.
  @Test func aStreamWithoutItsDoneLineIsNotWhole() {
    let cut = """
    data: {"type":"speech.start","format":"mp3","sampleRate":24000,"channels":1}
    data: {"type":"speech.audio.delta","audio":"AAAA"}
    """
    #expect(VoiceMakerWire.clip(Data(cut.utf8)) == .failure(.broken))
    let refused = """
    data: {"type":"error","code":"no_credit","message":"ElevenLabs says your credit is used up."}
    """
    #expect(VoiceMakerWire.clip(Data(refused.utf8)) == .failure(.code(.noCredit)))
  }

  /// Models and voices come from the maker's own list, prices as it gives them.
  @Test func modelsAndVoicesReadAsTheMakerGivesThem() throws {
    let models = """
    {"data":{"readAt":1798055100000,"speech":[
      {"id":"elevenlabs/eleven-v3","name":"ElevenLabs: Eleven v3","price":{"usd":80,"per":"million characters"},
       "voices":21,"maxCharacters":5000,"instructions":false},
      {"id":"openai/tts-1","name":"OpenAI: TTS-1","voices":9}
    ],"transcription":[
      {"id":"inworld/inworld-stt-1.5","name":"Inworld: STT-1.5","price":{"usd":0.1,"per":"hour"}}
    ]}}
    """
    let list = try #require(VoiceMakerWire.models(Data(models.utf8)))
    #expect(list.speech.map(\.id) == ["elevenlabs/eleven-v3", "openai/tts-1"])
    #expect(list.speech[0].price?.text(maker: "ElevenLabs") == "$80 a million characters")
    #expect(list.speech[1].price == nil)
    #expect(VoicePrice(usd: nil, per: nil).text(maker: "OpenAI") == "Price: see OpenAI", "No price is never a guess")
    #expect(VoicePrice(usd: 2.5, per: "hour").text(maker: "x") == "$2.50 an hour")
    #expect(VoicePrice(usd: 0.0043, per: "hour").text(maker: "x") == "$0.0043 an hour")
    #expect(VoicePrice(usd: 0.6, per: "million tokens", usdOut: 12).text(maker: "x") == "$0.60 in, $12 out a million tokens")
    #expect(VoicePrice(usd: 0, per: "hour").text(maker: "Deepgram") == "Free")
    #expect(list.speech[0].voicesNote == "21 voices")
    #expect(list.speech[1].voicesNote == "9 voices")
    #expect(list.transcription[0].price?.text(maker: "Inworld") == "$0.10 an hour")
    #expect(list.readAt != nil)

    let voices = """
    {"data":{"voices":[
      {"id":"JBFqnCBsd6RMkjVDRZzb","name":"George","about":"British, narration","language":"en","sample":"https://x/1.mp3"},
      {"id":"onwK4e9ZLuTAKqWW03F9","name":"Daniel","language":"en"}
    ]}}
    """
    let spoken = try #require(VoiceMakerWire.voices(Data(voices.utf8)))
    #expect(spoken.map(\.name) == ["George", "Daniel"])
    #expect(spoken[0].detail == "British, narration · en")
    #expect(spoken[0].sample == "https://x/1.mp3")
    #expect(spoken[1].sample == nil)
  }

  /// Ids reach the computer as they are, escaped once.
  @Test func anIdIsEscapedOnce() {
    let url = server(4110).endpoint(path: VoiceMakerWire.voicesPath("my-server"), query: [URLQueryItem(name: "model", value: "a/b-1")])
    #expect(url?.path() == "/api/experimental/voice/makers/my-server/voices")
    #expect(url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first?.value == "a/b-1")
  }

  /// A free recording is played as it is: the maker is never asked to speak.
  @Test func aFreeRecordingCostsNothing() async {
    let played = LockIsolated<String?>(nil)
    let store = TestStore(initialState: VoiceSettingsFeature.State(server: server(4110))) {
      VoiceSettingsFeature()
    } withDependencies: {
      $0.computerSpeech.sample = { address in
        played.setValue(address)
        return VoiceSpeechClip(audio: Data([1]), format: "", sampleRate: 0, channels: 1)
      }
      $0.computerSpeech.speak = { _, _ in
        Issue.record("Asked the maker to speak")
        throw VoiceSpeechError.broken
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    let voice = VoiceMakerVoice(id: "g", name: "George", sample: "https://example.com/g.mp3")
    await store.send(.makerSampleTapped(maker: makers[1], model: "m", voice: voice))
    await store.receive(\.makerSampleFinished)
    #expect(played.value == "https://example.com/g.mp3")
    #expect(store.state.previewingMakerVoice == nil)
  }
}
