import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// The call on this device alone: what it says of a reply, and whose turn it is.
struct FreeCallTextTests {
  @Test func onlyWholeSentencesAreSaidWhileAReplyIsWritten() {
    let first = FreeCallText.next(in: "Sure. I’ll look at the fol", from: 0, ended: false)
    #expect(first.pieces == ["Sure."])
    let second = FreeCallText.next(in: "Sure. I’ll look at the folder now.", from: first.offset, ended: true)
    #expect(second.pieces == ["I’ll look at the folder now."])
    #expect(FreeCallText.next(in: "Sure. I’ll look at the folder now.", from: second.offset, ended: true).pieces.isEmpty)
  }

  @Test func aNumberOrAnAbbreviationEndsNothing() {
    #expect(FreeCallText.next(in: "It is version 1. ", from: 0, ended: false).pieces.isEmpty)
    #expect(FreeCallText.next(in: "Use a list, e.g. this", from: 0, ended: false).pieces.isEmpty)
    #expect(FreeCallText.next(in: "It costs 1.5 dollars", from: 0, ended: false).pieces.isEmpty)
  }

  @Test func codeAndTablesAreNamedNotRead() {
    let code = "Run this:\n```sh\nrm -rf build\n```\nThen try again."
    #expect(FreeCallText.next(in: String(code.prefix(24)), from: 0, ended: false).pieces == ["Run this:"])
    let pieces = FreeCallText.next(in: code, from: 0, ended: true).pieces
    #expect(pieces == ["Run this:", FreeCallText.code, "Then try again."])
    let table = "Here:\n| a | b |\n|---|---|\n| 1 | 2 |\nThat is all."
    #expect(FreeCallText.next(in: table, from: 0, ended: true).pieces == ["Here:", FreeCallText.table, "That is all."])
  }

  @Test func addressesAndMarksAreNotSpelled() {
    let pieces = FreeCallText.pieces(of: "**See** https://www.example.com/a/b?c=1 for `notes`.")
    #expect(pieces == ["See example.com for notes."])
  }
}

/// A call whose microphone, ears, voice and time the test holds.
private actor FreeCallBench {
  let time = VoiceTestClock()
  let heard = AsyncThrowingStream<FreeCallEars.Heard, any Error>.makeStream()
  let audioEvents = AsyncStream<VoiceAudioEvent>.makeStream()
  let content = AsyncStream<[OpenCodeLiveContentEvent]>.makeStream()
  let rendered = LockIsolated<[String]>([])
  let flushes = LockIsolated(0)
  let events = LockIsolated<[VoiceCallEvent]>([])
  let call: FreeCallCoordinator
  private var reader: Task<Void, Never>?

  init() {
    let rendered = rendered, heardStream = heard.stream
    call = FreeCallCoordinator(
      ears: FreeCallEars(
        open: { FreeCallEars.Hearing(heard: heardStream, hear: { _ in }, settle: {}, stop: {}) },
        staysHere: { true }
      ),
      mouth: FreeCallMouth(render: { text, _ in
        rendered.withValue { $0.append(text) }
        return Data(repeating: 1, count: PCM.chunkFrames * 2)
      }),
      voice: { "" }, clock: time.clock
    )
  }

  func begin() async throws {
    let flushes = flushes, events = events, audioStream = audioEvents.stream
    let audio = VoiceAudioClient(start: {
      VoiceAudioSession(
        capture: AsyncStream { _ in }, events: audioStream, enqueue: { _, _ in },
        flush: { flushes.withValue { $0 += 1 }; return 50 }, setMuted: { _ in }, stop: {}
      )
    })
    let stream = try await call.start(atEar: false, audio: audio, content: content.stream)
    reader = Task { do { for try await event in stream { events.withValue { $0.append(event) } } } catch {} }
    await settle()
  }

  func settle() async { for _ in 0..<5 { await Task.megaYield() } }

  func say(_ text: String, final: Bool = true) async {
    heard.continuation.yield(.init(text: text, isFinal: final))
    await settle()
  }

  func pause(_ duration: Duration = .milliseconds(1_300)) async {
    await time.advance(by: duration)
    await settle()
  }

  func write(_ events: OpenCodeLiveContentEvent...) async {
    content.continuation.yield(events)
    await settle()
  }

  func drain() async {
    audioEvents.continuation.yield(.playbackDrained)
    await settle()
  }

  var requests: [String] {
    events.value.compactMap {
      if case let .functionCall(_, "delegate", arguments) = $0 { arguments["text"]?.stringValue } else { nil }
    }
  }

  func end() async {
    await call.end()
    reader?.cancel()
  }
}

@Suite(.serialized)
struct FreeCallCoordinatorTests {
  @Test func aPauseEndsTheTurnAndTheReplyIsSaidAsItIsWritten() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    #expect(bench.events.value == [.connected])
    await bench.say("What is in", final: false)
    await bench.pause(.milliseconds(700))
    #expect(await bench.requests.isEmpty, "Half a sentence is not a turn")
    await bench.say("What is in my Downloads?")
    await bench.pause()
    #expect(await bench.requests == ["What is in my Downloads?"])

    await bench.write(.textDelta(messageID: "m", ordinal: 0, delta: "Mostly photos. And two"))
    _ = await eventually { !bench.rendered.value.isEmpty }
    #expect(bench.rendered.value == ["Mostly photos."], "The first sentence is said before the second is written")
    await bench.write(.textEnded(messageID: "m", ordinal: 0, text: "Mostly photos. And two films."))
    await bench.call.completeFunction(callID: "free-1", output: "[COMPLETE] Mostly photos. And two films.")
    await bench.settle()
    #expect(bench.rendered.value == ["Mostly photos.", "And two films."], "Said once, not again when the work is done")
    await bench.drain()
    #expect(bench.events.value.suffix(2) == [
      .assistantDone(itemID: "free-reply-1", text: "Mostly photos. And two films."), .assistantPlaybackFinished,
    ])
    await bench.end()
  }

  @Test func aReplyThatNeverStreamedIsSaidWhenTheWorkIsDone() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    await bench.say("Hello")
    await bench.pause()
    await bench.call.completeFunction(callID: "free-1", output: "[COMPLETE] Hi there.")
    await bench.settle()
    #expect(bench.rendered.value == ["Hi there."])
    await bench.end()
  }

  /// A stream that dropped and came back missed the first step. The finished
  /// reply fills that in, and never tells the rest again.
  @Test func aGapInTheStreamNeverBringsTheWholeStoryBack() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    await bench.say("Sort my Downloads.")
    await bench.pause()
    await bench.write(.textEnded(messageID: "m2", ordinal: 0, text: "The films are moved."))
    await bench.drain()
    await bench.call.completeFunction(callID: "free-1", output: "[COMPLETE] I found the folder.\n\nThe films are moved.")
    await bench.settle()
    #expect(bench.rendered.value == ["The films are moved.", "I found the folder."])
    await bench.end()
  }

  @Test func talkingOverItStopsItAndIsTheNextTurn() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    await bench.say("Tell me about whales")
    await bench.pause()
    await bench.write(.textDelta(messageID: "m", ordinal: 0, delta: "Whales are large mammals. They"))
    await bench.say("Only the blue one please", final: false)
    #expect(bench.flushes.value == 1)
    await bench.write(.textEnded(messageID: "m", ordinal: 0, text: "Whales are large mammals. They live in the sea."))
    #expect(bench.rendered.value == ["Whales are large mammals."], "The rest of what was cut off is not said")
    await bench.say("Only the blue one please")
    await bench.pause()
    #expect(await bench.requests == ["Tell me about whales", "Only the blue one please"])
    await bench.end()
  }

  @Test func itsOwnVoiceInTheMicrophoneIsNobodysTurn() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    await bench.say("Tell me about whales")
    await bench.pause()
    await bench.write(.textEnded(messageID: "m", ordinal: 0, text: "Whales are large mammals."))
    await bench.say("whales are large")
    await bench.say("mhm")
    await bench.pause()
    #expect(bench.flushes.value == 0)
    #expect(await bench.requests.count == 1)
    await bench.end()
  }

  @Test func stopOnlySilences() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    await bench.say("Tell me about whales")
    await bench.pause()
    await bench.write(.textDelta(messageID: "m", ordinal: 0, delta: "Whales are large mammals. "))
    await bench.say("Okay, stop.")
    await bench.pause()
    await bench.write(.textEnded(messageID: "n", ordinal: 0, text: "More about whales."))
    #expect(bench.rendered.value == ["Whales are large mammals."])
    #expect(await bench.requests.count == 1)
    await bench.end()
  }

  @Test func aLongJobGetsAShortLineNowAndThen() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    await bench.say("Tidy the folder")
    await bench.pause()
    await bench.pause(.seconds(3))
    #expect(bench.rendered.value.isEmpty)
    await bench.pause(.seconds(4))
    #expect(bench.rendered.value == ["One moment, I’m on it."])
    await bench.drain()
    await bench.write(.toolCalled(messageID: "m", toolID: "t", input: .object([:])))
    await bench.pause(.seconds(10))
    #expect(bench.rendered.value.count == 1, "Not a running commentary")
    await bench.end()
  }

  @Test func aTapStopsIt() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    await bench.call.hush()
    #expect(bench.flushes.value == 0, "Nothing to stop")
    await bench.say("Hello")
    await bench.pause()
    await bench.write(.textEnded(messageID: "m", ordinal: 0, text: "Hello to you too."))
    await bench.call.hush()
    #expect(bench.flushes.value == 1)
    await bench.end()
  }
}

/// Who gets the free way, and what the wave does the first time.
@MainActor
@Suite(.serialized)
struct FreeTalkTests {
  let server = OpenCodeServer(url: "http://free.example:4096", username: "", password: "")
  let session = OpenCodeSession(id: "ses_free", title: "Free", projectID: "p", directory: "/Users/kit/project", updatedAt: .distantPast)

  private func withFreeTalk(_ body: () async -> Void) async {
    @Shared(.talkWay) var way
    @Shared(.talkIntroduced) var introduced
    @Shared(.openAIAPIKey) var key: String?
    @Shared(.voiceModeEnabled) var enabled = false
    let old = (way, introduced, key, enabled)
    $way.withLock { $0 = .automatic }
    $introduced.withLock { $0 = false }
    $key.withLock { $0 = nil }
    await withDependencies { $0.freeTalk.isOffered = { true } } operation: { await body() }
    $way.withLock { $0 = old.0 }
    $introduced.withLock { $0 = old.1 }
    $key.withLock { $0 = old.2 }
    $enabled.withLock { $0 = old.3 }
  }

  @Test func freeIsWhatEverybodyHasUntilAKeyIsThere() async {
    await withFreeTalk {
      #expect(TalkWay.isFree(.automatic, hasPhoneKey: false, voiceServer: .automatic))
      #expect(!TalkWay.isFree(.automatic, hasPhoneKey: true, voiceServer: .automatic))
      #expect(!TalkWay.isFree(.automatic, hasPhoneKey: false, voiceServer: .phone))
      #expect(TalkWay.isFree(.free, hasPhoneKey: true, voiceServer: .phone))
      #expect(!TalkWay.isFree(.ownKey, hasPhoneKey: false, voiceServer: .automatic))
      #expect(VoiceRoutePreferences().route(server: server) == .onDevice)
    }
  }

  @Test func theFirstTapSaysWhatACallIsAndStartTalkingStartsIt() async {
    await withFreeTalk {
      let started = LockIsolated(0)
      let store = TestStore(initialState: SessionFeature.State(server: server, session: session)) { SessionFeature() } withDependencies: {
        $0.freeTalk.isOffered = { true }
        $0.voiceCall.startFree = { _ in
          started.withValue { $0 += 1 }
          return AsyncThrowingStream { _ in }
        }
      }
      store.exhaustivity = .off(showSkippedAssertions: false)
      await store.send(.talkTapped(.composer)) { $0.talkNeed = .first }
      await store.send(.talkFreeTapped) { $0.talkNeed = nil }
      await store.send(.talkSetupClosed)
      await store.receive(\.voiceTapped)
      // The call's page starts it once it is up.
      await store.send(.voice(.presented(.startIfNeeded)))
      await store.receive(\.voice.presented.start)
      #expect(store.state.voice?.activeRoute == .onDevice)
      #expect(store.state.talkIntroduced)
      #expect(store.state.voiceModeEnabled)
      await store.skipInFlightEffects(strict: false)
    }
  }

  @Test func aPickedVoiceWithoutItsKeyStillLetsOneTalk() async {
    await withFreeTalk {
      let state = SessionFeature.State(server: server, session: session)
      state.$talkWay.withLock { $0 = .ownKey }
      state.$voiceModelsByServer.withLock {
        $0[server.persistenceID] = .listed([ServerVoiceModel(model: "gpt-live-1", provider: "openai", available: false)])
      }
      let store = TestStore(initialState: state) { SessionFeature() } withDependencies: {
        $0.freeTalk.isOffered = { true }
        $0.voiceCall.startFree = { _ in AsyncThrowingStream { _ in } }
      }
      store.exhaustivity = .off(showSkippedAssertions: false)
      await store.send(.talkTapped(.composer)) { $0.talkNeed = .key }
      await store.send(.talkFreeTapped) { $0.talkNeed = nil }
      await store.send(.talkSetupClosed)
      await store.receive(\.voiceTapped)
      // The call's page starts it once it is up.
      await store.send(.voice(.presented(.startIfNeeded)))
      await store.receive(\.voice.presented.start)
      #expect(store.state.voice?.activeRoute == .onDevice)
      await store.skipInFlightEffects(strict: false)
    }
  }

  @Test func whatIsSaidGoesToTheSessionInItsOwnWords() async {
    var state = VoiceFeature.State(server: server, session: session)
    state.phase = .live
    state.activeRoute = .onDevice
    let sent = LockIsolated<[String]>([])
    let store = TestStore(initialState: state) { VoiceFeature() } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 100)
      $0.voiceWork.submit = { _, text throws(OpenCodeClientError) in
        sent.withValue { $0.append(text) }
        throw OpenCodeClientError(message: "Enough for this test")
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.callEvent(.userTranscript(itemID: "free-1", text: "What is in my Downloads?", final: true)))
    await store.send(.callEvent(.functionCall(
      callID: "free-1", name: "delegate", arguments: .object(["text": .string("What is in my Downloads?")])
    )))
    await store.receive(\.workFailed)
    #expect(sent.value.count == 1)
    #expect(sent.value.first?.hasPrefix(VoiceHandoff.freeHeader) == true)
    #expect(sent.value.first.flatMap(VoiceHandoff.parse)?.displayText == "What is in my Downloads?")
    await store.skipInFlightEffects(strict: false)
  }
}
