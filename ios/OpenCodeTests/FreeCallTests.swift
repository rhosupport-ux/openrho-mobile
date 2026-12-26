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

  /// A real run on a real engine, six steps 40 s apart, as recorded: each
  /// step's sentence is said while its tool runs, never saved for the end.
  @Test func everyStepOfARealRunIsSaidAsItArrives() async throws {
    let bench = FreeCallBench()
    try await bench.begin()
    await bench.say("Do the six steps.")
    await bench.pause()
    let decoder = JSONDecoder()
    var ended = 0
    for frame in Self.sixSteps {
      guard case let .contentBatch(_, events)? = try OpenCodeClient.decodeStreamFrame(Data(frame.utf8), decoder: decoder)
      else { continue }
      bench.content.continuation.yield(events)
      await bench.settle()
      guard events.contains(where: { if case .stepEnded = $0 { true } else { false } }) else { continue }
      ended += 1
      let due = (1...ended).map { "Step \($0) is starting." }
      _ = await eventually { bench.rendered.value.count >= ended }
      #expect(bench.rendered.value == due, "Said by the time step \(ended) is over")
      await bench.drain()
    }
    #expect(ended == 6)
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

  private static let sixSteps = [
    #"{"id":"evt_2b1855db80017yfycqX6anv2pN","created":1798274637240,"type":"session.step.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","agent":"build","model":{"id":"deepseek-v4.1-flash-free","providerID":"opencode","variant":"default"},"assistantMessageID":"msg_2b18558bb001jSjzD8K7g7i1xZ","started":1798274635969},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":5,"version":1}}"#,
    #"{"id":"evt_2b18561bc002KVyWk15KH4xVAU","created":1798274638268,"type":"session.text.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18558bb001jSjzD8K7g7i1xZ","ordinal":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":7,"version":1}}"#,
    #"{"id":"evt_2b18561c7001Q0Ooi0F7hoZJhb","created":1798274638279,"type":"session.text.delta","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18558bb001jSjzD8K7g7i1xZ","ordinal":0,"delta":"Step 1 is starting."}}"#,
    #"{"id":"evt_2b18561c7002nWl1RW46SSibIK","created":1798274638279,"type":"session.tool.input.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18558bb001jSjzD8K7g7i1xZ","id":"call_538d323b332443578c38d1ea","name":"shell"},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":8,"version":1}}"#,
    #"{"id":"evt_2b185624a001Kj487Qv7vUPrQ9","created":1798274638410,"type":"session.tool.called","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18558bb001jSjzD8K7g7i1xZ","id":"call_538d323b332443578c38d1ea","input":{"command":"sleep 40"},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":11,"version":1}}"#,
    #"{"id":"evt_2b18562510012UNeXByWRs0SFw","created":1798274638417,"type":"session.text.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18558bb001jSjzD8K7g7i1xZ","ordinal":0,"text":"Step 1 is starting."},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":12,"version":1}}"#,
    #"{"id":"evt_2b185fea6001tsX6mpjC5mRzil","created":1798274678438,"type":"session.tool.success","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18558bb001jSjzD8K7g7i1xZ","id":"call_538d323b332443578c38d1ea","content":[{"type":"text","text":"(no output)"}],"metadata":{"status":"completed","truncated":false,"exit":0},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":14,"version":2}}"#,
    #"{"id":"evt_2b185feac0012rBy8lNPG2S6ma","created":1798274678444,"type":"session.step.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18558bb001jSjzD8K7g7i1xZ","finish":"tool-calls","rawFinish":"tool_calls","tokens":{"input":15641,"output":44,"reasoning":162,"cache":{"read":256,"write":0}},"cost":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":15,"version":1}}"#,
    #"{"id":"evt_2b18604cb001P1WG1tYICQg8kH","created":1798274680011,"type":"session.step.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","agent":"build","model":{"id":"deepseek-v4.1-flash-free","providerID":"opencode","variant":"default"},"assistantMessageID":"msg_2b185fec4001BcL5jCCQ2inCqW","started":1798274678481},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":16,"version":1}}"#,
    #"{"id":"evt_2b18604ce001cfUJrs0JXjmIaq","created":1798274680014,"type":"session.text.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b185fec4001BcL5jCCQ2inCqW","ordinal":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":17,"version":1}}"#,
    #"{"id":"evt_2b1860505001jn2ofR26dStaMy","created":1798274680069,"type":"session.text.delta","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b185fec4001BcL5jCCQ2inCqW","ordinal":0,"delta":"Step 2 is starting."}}"#,
    #"{"id":"evt_2b1860505002YzP33UqTn7Zy2V","created":1798274680069,"type":"session.tool.input.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b185fec4001BcL5jCCQ2inCqW","id":"call_3674bf2149b54e128b938fee","name":"shell"},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":18,"version":1}}"#,
    #"{"id":"evt_2b186057b001p9H2FYb0x5JMWA","created":1798274680187,"type":"session.tool.called","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b185fec4001BcL5jCCQ2inCqW","id":"call_3674bf2149b54e128b938fee","input":{"command":"sleep 40"},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":20,"version":1}}"#,
    #"{"id":"evt_2b186057e0013exUZLs2OvIK5E","created":1798274680190,"type":"session.text.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b185fec4001BcL5jCCQ2inCqW","ordinal":0,"text":"Step 2 is starting."},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":21,"version":1}}"#,
    #"{"id":"evt_2b186a1cd001IGQrM7qCWuIqNz","created":1798274720205,"type":"session.tool.success","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b185fec4001BcL5jCCQ2inCqW","id":"call_3674bf2149b54e128b938fee","content":[{"type":"text","text":"(no output)"}],"metadata":{"status":"completed","truncated":false,"exit":0},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":23,"version":2}}"#,
    #"{"id":"evt_2b186a1d30018bry1Extud3DoF","created":1798274720211,"type":"session.step.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b185fec4001BcL5jCCQ2inCqW","finish":"tool-calls","rawFinish":"tool_calls","tokens":{"input":244,"output":44,"reasoning":1,"cache":{"read":15872,"write":0}},"cost":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":24,"version":1}}"#,
    #"{"id":"evt_2b186a6b0001ETtVwCNwVWWirH","created":1798274721456,"type":"session.step.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","agent":"build","model":{"id":"deepseek-v4.1-flash-free","providerID":"opencode","variant":"default"},"assistantMessageID":"msg_2b186a1e8001GhGaLJfnoxsw6j","started":1798274720242},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":25,"version":1}}"#,
    #"{"id":"evt_2b186a6c20016R3fJZVx0dxb0u","created":1798274721474,"type":"session.text.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b186a1e8001GhGaLJfnoxsw6j","ordinal":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":26,"version":1}}"#,
    #"{"id":"evt_2b186a6cd001yfP9mzOVfFeQyS","created":1798274721485,"type":"session.text.delta","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b186a1e8001GhGaLJfnoxsw6j","ordinal":0,"delta":"Step 3 is starting."}}"#,
    #"{"id":"evt_2b186a6cd0027RzqhkUZdiDqeK","created":1798274721485,"type":"session.tool.input.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b186a1e8001GhGaLJfnoxsw6j","id":"call_f5793595ba2f46e2b44da91d","name":"shell"},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":27,"version":1}}"#,
    #"{"id":"evt_2b186a7c8001P8KzTNGRS78tzU","created":1798274721736,"type":"session.tool.called","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b186a1e8001GhGaLJfnoxsw6j","id":"call_f5793595ba2f46e2b44da91d","input":{"command":"sleep 40"},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":29,"version":1}}"#,
    #"{"id":"evt_2b186a7cb001cStOPRkBWv9nct","created":1798274721739,"type":"session.text.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b186a1e8001GhGaLJfnoxsw6j","ordinal":0,"text":"Step 3 is starting."},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":30,"version":1}}"#,
    #"{"id":"evt_2b187441a001LJBhYyDcHtxTRD","created":1798274761754,"type":"session.tool.success","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b186a1e8001GhGaLJfnoxsw6j","id":"call_f5793595ba2f46e2b44da91d","content":[{"type":"text","text":"(no output)"}],"metadata":{"status":"completed","truncated":false,"exit":0},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":32,"version":2}}"#,
    #"{"id":"evt_2b187441f001HZLvRti60mfGd0","created":1798274761759,"type":"session.step.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b186a1e8001GhGaLJfnoxsw6j","finish":"tool-calls","rawFinish":"tool_calls","tokens":{"input":302,"output":44,"reasoning":1,"cache":{"read":15872,"write":0}},"cost":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":33,"version":1}}"#,
    #"{"id":"evt_2b187496b001ozP97u1Aj1pH7r","created":1798274763115,"type":"session.step.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","agent":"build","model":{"id":"deepseek-v4.1-flash-free","providerID":"opencode","variant":"default"},"assistantMessageID":"msg_2b18744360010icnLEWBDqrMUy","started":1798274761793},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":34,"version":1}}"#,
    #"{"id":"evt_2b1874974001YXyh6ooF1nMbC6","created":1798274763124,"type":"session.text.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18744360010icnLEWBDqrMUy","ordinal":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":35,"version":1}}"#,
    #"{"id":"evt_2b187498f001zi2pAkorUulQ1n","created":1798274763151,"type":"session.text.delta","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18744360010icnLEWBDqrMUy","ordinal":0,"delta":"Step 4 is starting."}}"#,
    #"{"id":"evt_2b187498f002IIugnOHTpNo3Wc","created":1798274763151,"type":"session.tool.input.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18744360010icnLEWBDqrMUy","id":"call_d1a79a7ae079469c8b331a2a","name":"shell"},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":36,"version":1}}"#,
    #"{"id":"evt_2b18749f4001khXbPwK5D0M8bl","created":1798274763252,"type":"session.tool.called","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18744360010icnLEWBDqrMUy","id":"call_d1a79a7ae079469c8b331a2a","input":{"command":"sleep 40"},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":38,"version":1}}"#,
    #"{"id":"evt_2b18749fa0013Cv6e0QEjaPHmZ","created":1798274763258,"type":"session.text.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18744360010icnLEWBDqrMUy","ordinal":0,"text":"Step 4 is starting."},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":39,"version":1}}"#,
    #"{"id":"evt_2b187e6770016Pu1wjfs0fkNUv","created":1798274803319,"type":"session.tool.success","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18744360010icnLEWBDqrMUy","id":"call_d1a79a7ae079469c8b331a2a","content":[{"type":"text","text":"(no output)"}],"metadata":{"status":"completed","truncated":false,"exit":0},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":41,"version":2}}"#,
    #"{"id":"evt_2b187e67b0016nSTVpZL1h0hOD","created":1798274803323,"type":"session.step.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b18744360010icnLEWBDqrMUy","finish":"tool-calls","rawFinish":"tool_calls","tokens":{"input":360,"output":44,"reasoning":1,"cache":{"read":15872,"write":0}},"cost":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":42,"version":1}}"#,
    #"{"id":"evt_2b187eb7e001maL69msxjZ7lD7","created":1798274804606,"type":"session.step.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","agent":"build","model":{"id":"deepseek-v4.1-flash-free","providerID":"opencode","variant":"default"},"assistantMessageID":"msg_2b187e692001fKVl2DfeUdNWAP","started":1798274803359},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":43,"version":1}}"#,
    #"{"id":"evt_2b187eb8100156ZxzXmdQ4uv0u","created":1798274804609,"type":"session.text.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b187e692001fKVl2DfeUdNWAP","ordinal":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":44,"version":1}}"#,
    #"{"id":"evt_2b187eba5001pfYEE6o7s90u7e","created":1798274804645,"type":"session.text.delta","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b187e692001fKVl2DfeUdNWAP","ordinal":0,"delta":"Step 5 is starting."}}"#,
    #"{"id":"evt_2b187eba5002qAQMhoi10ixlL4","created":1798274804645,"type":"session.tool.input.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b187e692001fKVl2DfeUdNWAP","id":"call_e302ffc8dc2a408386dc8fa3","name":"shell"},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":45,"version":1}}"#,
    #"{"id":"evt_2b187ec1b001BdEfnnBP1LhtuE","created":1798274804763,"type":"session.tool.called","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b187e692001fKVl2DfeUdNWAP","id":"call_e302ffc8dc2a408386dc8fa3","input":{"command":"sleep 40"},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":47,"version":1}}"#,
    #"{"id":"evt_2b187ec1e00165IX1eTEKdkH3p","created":1798274804766,"type":"session.text.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b187e692001fKVl2DfeUdNWAP","ordinal":0,"text":"Step 5 is starting."},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":48,"version":1}}"#,
    #"{"id":"evt_2b188886b0010kaO57QNPPgqZu","created":1798274844779,"type":"session.tool.success","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b187e692001fKVl2DfeUdNWAP","id":"call_e302ffc8dc2a408386dc8fa3","content":[{"type":"text","text":"(no output)"}],"metadata":{"status":"completed","truncated":false,"exit":0},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":50,"version":2}}"#,
    #"{"id":"evt_2b188887300127qle4jRXQ60KW","created":1798274844787,"type":"session.step.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b187e692001fKVl2DfeUdNWAP","finish":"tool-calls","rawFinish":"tool_calls","tokens":{"input":418,"output":44,"reasoning":1,"cache":{"read":15872,"write":0}},"cost":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":51,"version":1}}"#,
    #"{"id":"evt_2b1888d56001Cn0h0INNDsalBf","created":1798274846038,"type":"session.step.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","agent":"build","model":{"id":"deepseek-v4.1-flash-free","providerID":"opencode","variant":"default"},"assistantMessageID":"msg_2b1888884001Rbn70C4DuqOPkt","started":1798274844813},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":52,"version":1}}"#,
    #"{"id":"evt_2b1888d5a001gB1XufbW0Oihqc","created":1798274846043,"type":"session.text.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b1888884001Rbn70C4DuqOPkt","ordinal":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":53,"version":1}}"#,
    #"{"id":"evt_2b1888d84001rjeoYUnT2pvXCo","created":1798274846084,"type":"session.text.delta","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b1888884001Rbn70C4DuqOPkt","ordinal":0,"delta":"Step 6 is starting."}}"#,
    #"{"id":"evt_2b1888d84002xmla7fGybZPqHz","created":1798274846084,"type":"session.tool.input.started","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b1888884001Rbn70C4DuqOPkt","id":"call_0e4b4c4acba548269fdbbc06","name":"shell"},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":54,"version":1}}"#,
    #"{"id":"evt_2b1888df7001S70h00iy3t5efs","created":1798274846199,"type":"session.tool.called","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b1888884001Rbn70C4DuqOPkt","id":"call_0e4b4c4acba548269fdbbc06","input":{"command":"sleep 40"},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":56,"version":1}}"#,
    #"{"id":"evt_2b1888dfa001kXocQZj08kEKdm","created":1798274846202,"type":"session.text.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b1888884001Rbn70C4DuqOPkt","ordinal":0,"text":"Step 6 is starting."},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":57,"version":1}}"#,
    #"{"id":"evt_2b1892a49001H2CjLsGpIQrxcN","created":1798274886217,"type":"session.tool.success","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b1888884001Rbn70C4DuqOPkt","id":"call_0e4b4c4acba548269fdbbc06","content":[{"type":"text","text":"(no output)"}],"metadata":{"status":"completed","truncated":false,"exit":0},"executed":false},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":59,"version":2}}"#,
    #"{"id":"evt_2b1892a4c001ZqYeG9BOPU0EBh","created":1798274886220,"type":"session.step.ended","data":{"sessionID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","assistantMessageID":"msg_2b1888884001Rbn70C4DuqOPkt","finish":"tool-calls","rawFinish":"tool_calls","tokens":{"input":220,"output":44,"reasoning":1,"cache":{"read":16128,"write":0}},"cost":0},"durable":{"aggregateID":"ses_d4e7ab16cffe3uYQvZGndBKIHa","seq":60,"version":1}}"#,
  ]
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
