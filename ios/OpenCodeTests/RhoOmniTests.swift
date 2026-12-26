// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Rho's words for the chats, over the same tools the other voices' delegator uses.
@Suite("RHOBEAR Omni, the chats")
nonisolated struct RhoOmniChatsTests {
  private func words(_ pairs: [String: String] = [:]) -> RealtimeJSON { .object(pairs.mapValues { .string($0) }) }

  /// What the tools were asked, and Rho's answer.
  private func ask(
    _ name: String, _ arguments: [String: String] = [:], _ answers: [String: String], asked: LockIsolated<[String]> = LockIsolated([])
  ) async throws(OpenCodeClientError) -> String {
    try await RhoOmniChats.run(name, arguments: words(arguments), directory: "/front") { tool, given in
      asked.withValue { $0.append("\(tool) \(given)") }
      return answers[tool] ?? ""
    }
  }

  private func refused(_ name: String, _ arguments: [String: String] = [:], _ answers: [String: String] = [:]) async -> String {
    do {
      let answer = try await ask(name, arguments, answers)
      Issue.record("Expected a reason, got \(answer)")
      return ""
    } catch {
      return error.message
    }
  }

  @Test func aChatSaysWhetherItWorksWaitsOrAsks() async throws {
    let rows = """
    [{"id":"a","title":"Roof","project":"house","working":true,"needs_input":false,"on_screen":true,"unread":false},
     {"id":"b","title":"Invoice","project":"books","working":true,"needs_input":true,"on_screen":false,"unread":true},
     {"id":"c","title":"Old","project":"books","working":false,"needs_input":"unknown","on_screen":false,"unread":"unknown"}]
    """
    let asked = LockIsolated<[String]>([])
    let listed = try await ask("chats.list", [:], ["list_sessions": rows], asked: asked)
    #expect(RhoOmniChats.parse(listed) == .array([
      .object(["id": .string("a"), "title": .string("Roof"), "state": .string("working"), "folder": .string("house"), "on_screen": .bool(true)]),
      .object(["id": .string("b"), "title": .string("Invoice"), "state": .string("asks"), "folder": .string("books"), "unread": .bool(true)]),
      .object(["id": .string("c"), "title": .string("Old"), "state": .string("finished"), "folder": .string("books")]),
    ]))
    _ = try await ask("chats.list", ["search": "roof"], ["search_sessions": "[]"], asked: asked)
    #expect(asked.value == ["list_sessions {}", #"search_sessions {"query":"roof"}"#])
  }

  @Test func aChatIsReadInTheOrderItWasWritten() async throws {
    let read = try await ask("chats.read", ["chat": "a"], ["read_session": #"{"title":"Roof","messages":["user: Compare: both quotes","assistant: The first is cheaper."]}"#])
    #expect(read == #"[{"from":"you","text":"Compare: both quotes"},{"from":"agent","text":"The first is cheaper."}]"#)
  }

  @Test func aLongAnswerLosesItsOldestMessagesNeverTheNewest() async throws {
    let lines = (1...40).map { "\"assistant: \($0) \(String(repeating: "x", count: 900))\"" }.joined(separator: ",")
    let answer = try await ask("chats.read", ["chat": "a"], ["read_session": "{\"messages\":[\(lines)]}"])
    #expect(answer.utf8.count <= RhoOmniChats.answerLimit)
    #expect(answer.contains("40 xxx") && !answer.contains("\"1 xxx"))
  }

  @Test func aMessageThatWasNotTakenIsNeverCalledSent() async throws {
    let asked = LockIsolated<[String]>([])
    _ = try await ask("chats.send", ["chat": "a", "message": "Use the cheaper quote."], ["send_message": #"{"sent_to":"Roof"}"#], asked: asked)
    #expect(asked.value == [#"send_message {"session_id":"a","text":"Use the cheaper quote."}"#])
    #expect(await refused("chats.send", ["chat": "a", "message": "Yes"], ["send_message": #"{"not_sent":true,"note":"…"}"#]).hasPrefix("Not sent"))
    #expect(await refused("chats.send", ["chat": "z", "message": "Yes"], ["send_message": #"{"error":"No such session."}"#]) == "No such session.")
    _ = await refused("chats.send", ["chat": "a"])
    #expect(try await ask("chats.stop", ["chat": "a"], ["interrupt_session": #"{"interrupted":"Roof"}"#], asked: asked) == #"{"interrupted":"Roof"}"#)
  }

  @Test func aNewChatStartsInTheFolderThatWasSaidOrTheOneInFront() async throws {
    let answers = [
      "list_projects": #"[{"name":"books","directory":"/work/books"},{"name":"roof","directory":"/work/roof"},{"name":"roof","directory":"/old/roof"}]"#,
      "create_session": #"{"created":"new","project":"books"}"#,
    ]
    let asked = LockIsolated<[String]>([])
    let made = try await ask("chats.start", ["message": "The invoice", "folder": "Books"], answers, asked: asked)
    #expect(made == #"{"folder":"books","id":"new","title":""}"#)
    _ = try await ask("chats.start", [:], answers, asked: asked)
    #expect(asked.value == [
      "list_projects {}", #"create_session {"directory":"/work/books","text":"The invoice"}"#, #"create_session {"directory":"/front"}"#,
    ])
    let twice = await refused("chats.start", ["folder": "roof"], answers)
    #expect(twice.contains("in work") && twice.contains("in old") && !twice.contains("/"), "Which one, without saying a path: \(twice)")
    #expect(await refused("chats.start", ["folder": "garden"], answers).contains("books"))
  }

  /// Rho counts `{"error": …}` as failed and says the sentence.
  @Test func anAnswerThatFailedSaysWhy() {
    #expect(RhoOmniChats.problem(RhoOmniChats.failure("Away")) == "Away")
    #expect(RhoOmniChats.problem("[]") == nil)
    #expect(RhoOmniChats.problem(#"{"id":"a"}"#) == nil)
    #expect(RhoOmniChats.answered(chat: "a", title: "Roof", text: String(repeating: "ä", count: 20_000)).utf8.count < 12_200)
  }
}

@Suite("RHOBEAR Omni, the account's calls")
nonisolated struct RhoVoiceClientTests {
  private func client(
    token: String? = "account", asked: LockIsolated<[URLRequest]> = LockIsolated([]), _ answers: [String: (Int, String)]
  ) -> RhoVoiceClient {
    .make(token: { token }, send: { request in
      asked.withValue { $0.append(request) }
      let path = request.url!.path.replacingOccurrences(of: "/v1/voice/", with: "")
      guard let (status, body) = answers[path] else { throw URLError(.notConnectedToInternet) }
      return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    })
  }

  private static let opened = #"{"session":{"id":"s1"},"transport":{"type":"livekit","url":"wss://door","token":"once"}}"#

  private func failure(_ body: () async throws -> RhoVoiceSession) async -> RhoVoiceError? {
    do {
      _ = try await body()
      return nil
    } catch {
      return error as? RhoVoiceError
    }
  }

  @Test func omniIsOfferedOnlyWhereRhobearListsIt() async throws {
    let voices = #"{"voices":[{"id":"v1","title":"Alba","credit":"“Casual” by Alba MacKenna"},{"id":"v2"}]}"#
    let open = try await client(["models": (200, #"{"engines":[{"id":"rhobear-omni"}]}"#), "voices": (200, voices)]).offer()
    #expect(open?.voices.map(\.name) == ["Alba", "v2"])
    #expect(open?.voice("v1")?.credit == "“Casual” by Alba MacKenna")
    #expect(open?.voice("gone") == nil)
    #expect(try await client(["models": (404, "")]).offer() == nil)
    #expect(try await client(["models": (200, #"{"engines":[]}"#)]).offer() == nil)
    #expect(try await client(token: nil, [:]).offer() == nil, "Nobody is signed in")
    await #expect(throws: URLError.self, "No answer is not a no") { try await client([:]).offer() }
  }

  @Test func aCallOpensWithTheAccountAndSaysWhatThisAppCanDo() async throws {
    let asked = LockIsolated<[URLRequest]>([])
    let rho = client(asked: asked, ["session": (201, Self.opened), "session/s1/resume": (200, Self.opened)])
    let session = try await rho.createSession("v1")
    #expect(session == RhoVoiceSession(id: "s1", url: "wss://door", token: "once"))
    #expect(!"\(session)".contains("once"), "The way in is never in a log")
    let request = try #require(asked.value.first)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer account")
    let body = RhoOmniChats.parse(String(decoding: request.httpBody ?? Data(), as: UTF8.self))
    #expect(body?["engine"] == .string("rhobear-omni"))
    #expect(body?["transport"] == .string("livekit"))
    #expect(body?["voice"] == .string("v1"))
    #expect(body?["tools"] == .array(["chats.list", "chats.read", "chats.send", "chats.start", "chats.open", "chats.stop"].map { .string($0) }))
    #expect(try await rho.resumeSession("s1") == session)
  }

  @Test func aCallThatDoesNotOpenSaysWhy() async {
    #expect(await failure { try await client(token: nil, [:]).createSession(nil) } == .signIn)
    #expect(await failure { try await client(["session": (401, "")]).createSession(nil) } == .signIn)
    #expect(await failure { try await client(["session": (404, "")]).createSession(nil) } == .notOpen)
    #expect(await failure { try await client(["session": (200, "{}")]).createSession(nil) } == .invalidResponse)
    let full = await failure { try await client(["session": (429, #"{"error":{"code":"busy","message":"Many people are talking. Try again soon."}}"#)]).createSession(nil) }
    #expect(full?.errorDescription == "Many people are talking. Try again soon.")
    #expect(await failure { try await client(["session/s1/resume": (410, "")]).resumeSession("s1") }?.isOver == true)
  }
}

@MainActor
@Suite("RHOBEAR Omni, the call", .serialized)
struct RhoOmniCallTests {
  private final class Line {
    let room = AsyncThrowingStream<RhoOmniServerEvent, any Error>.makeStream()
    let microphone = AsyncStream<Data>.makeStream()
    let audioEvents = AsyncStream<VoiceAudioEvent>.makeStream()
    let sent = LockIsolated<[RhoOmniCommand]>([])
    let played = LockIsolated<[Data]>([])
    let opened = LockIsolated<[String]>([])
    let coordinator = RhoOmniCallCoordinator(timing: {
      var timing = VoiceCallTiming.live
      timing.retryDelays = [0, 0]
      return timing
    }())

    func start(resume: @escaping @Sendable () throws -> Void = {}) async throws -> AsyncThrowingStream<VoiceCallEvent, any Error> {
      let (room, microphone, audioEvents, sent, played, opened) = (room, microphone, audioEvents, sent, played, opened)
      let rhobear = RhoVoiceClient(
        offer: { nil },
        createSession: { voice in
          opened.withValue { $0.append("open \(voice ?? "-")") }
          return RhoVoiceSession(id: "s1", url: "wss://door", token: "once")
        },
        resumeSession: { id in
          opened.withValue { $0.append("resume \(id)") }
          try resume()
          return RhoVoiceSession(id: id, url: "wss://door", token: "again")
        },
        endSession: { id in opened.withValue { $0.append("end \(id)") } }
      )
      var config = RealtimeSessionConfig(instructions: "", tools: [])
      config.engine = .rhobearOmni
      config.rhoVoiceID = "v1"
      return try await coordinator.start(
        config: config,
        omni: RhoOmniClient(connect: { session in
          RhoOmniConnection(
            events: session.token == "once" ? room.stream : AsyncThrowingStream { _ in },
            send: { command in sent.withValue { $0.append(command) } }, close: {}
          )
        }),
        rhobear: rhobear,
        audio: VoiceAudioClient(start: {
          VoiceAudioSession(
            capture: microphone.stream, events: audioEvents.stream,
            enqueue: { pcm, _ in played.withValue { $0.append(pcm) } },
            flush: { 0 }, setMuted: { _ in }, stop: {}
          )
        })
      )
    }
  }

  private func until(_ isDone: () -> Bool) async {
    for _ in 0..<2_000 where !isDone() { try? await Task.sleep(for: .milliseconds(2)) }
    #expect(isDone())
  }

  @Test func theCallHearsSpeaksAndHandsOverWhatRhoAsksFor() async throws {
    let line = Line()
    var events = try await line.start().makeAsyncIterator()
    #expect(try await events.next() == .connected)
    #expect(line.opened.value == ["open v1"])

    line.microphone.continuation.yield(Data([1, 2]))
    await until { line.sent.value == [.appendAudio(Data([1, 2]))] }

    line.room.continuation.yield(.inputTranscript(utteranceID: "u", text: "What is the", final: false))
    line.room.continuation.yield(.inputTranscript(utteranceID: "u", text: "What is the roof chat doing?", final: true))
    #expect(try await events.next() == .userSpeechStarted)
    #expect(try await events.next() == .userTranscript(itemID: "u", text: "What is the", final: false))
    #expect(try await events.next() == .userTranscript(itemID: "u", text: "What is the roof chat doing?", final: true))

    line.room.continuation.yield(.functionCall(callID: "r1", name: "chats.read", arguments: .object(["chat": .string("a")])))
    #expect(try await events.next() == .functionCall(callID: "r1", name: "chats.read", arguments: .object(["chat": .string("a")])))
    await line.coordinator.completeFunction(callID: "r1", output: "[]")
    await line.coordinator.completeFunction(callID: "r1", output: "[]")
    await line.coordinator.chatAnswered(chat: "a", title: "Roof", text: "Done.")
    #expect(line.sent.value.dropFirst() == [.functionOutput(callID: "r1", output: "[]"), .chatAnswered(chat: "a", title: "Roof", text: "Done.")])

    line.room.continuation.yield(.outputTranscriptDelta(responseID: "o", delta: "It is "))
    line.room.continuation.yield(.outputTranscriptDelta(responseID: "o", delta: "done."))
    line.room.continuation.yield(.responseDone(responseID: "o"))
    #expect(try await events.next() == .assistantDelta(itemID: "o", delta: "It is "))
    #expect(try await events.next() == .assistantDelta(itemID: "o", delta: "done."))
    #expect(try await events.next() == .assistantDone(itemID: "o", text: "It is done."))
    await line.coordinator.end()
    #expect(line.opened.value == ["open v1", "end s1"])
  }

  /// The room's sound never stops; what is silent must not count as Rho speaking.
  @Test func silenceIsNotPlayedOnceHeHasStopped() async throws {
    let line = Line()
    var events = try await line.start().makeAsyncIterator()
    _ = try await events.next()
    let silence = Data(count: 4_800)
    let voice = Data(repeating: 0x11, count: 4_800)
    for pcm in [silence, voice, silence, silence, silence, silence, silence] { line.room.continuation.yield(.outputAudio(pcm)) }
    line.room.continuation.yield(.responseDone(responseID: "after"))
    #expect(try await events.next() == .assistantDone(itemID: "after", text: ""))
    #expect(line.played.value == [voice, silence, silence, silence], "100 ms each: 300 ms of his pauses are his turn")
    await line.coordinator.end()
  }

  @Test func aLostLineJoinsTheSameCallAgain() async throws {
    let line = Line()
    var events = try await line.start().makeAsyncIterator()
    _ = try await events.next()
    line.room.continuation.yield(.closed(reason: "network", recoverable: true))
    #expect(try await events.next() == .reconnecting)
    #expect(try await events.next() == .reconnected)
    #expect(line.opened.value == ["open v1", "resume s1"])
    await line.coordinator.end()
  }

  @Test func aCallThatIsOverEndsWithoutAnError() async throws {
    for isLost in [false, true] {
      let line = Line()
      var events = try await line.start(resume: { throw RhoVoiceError.rejected(status: 410, message: "Over") }).makeAsyncIterator()
      _ = try await events.next()
      line.room.continuation.yield(.closed(reason: "over", recoverable: isLost))
      if isLost { #expect(try await events.next() == .reconnecting) }
      #expect(try await events.next() == nil)
    }
  }
}

@MainActor
extension VoiceFeatureTests {
  /// Rho names one thing; the phone does it with its own hands and answers him, no other model asked.
  @Test func rhoStartsAChatWithThePhonesOwnHands() async {
    let calls = LockIsolated<[String]>([])
    let answers = LockIsolated<[String]>([])
    let started = LockIsolated<[RealtimeSessionConfig]>([])
    let (events, continuation) = AsyncThrowingStream<VoiceCallEvent, any Error>.makeStream()
    let server = server
    let store = makeStore(apiKey: nil) {
      $0.voiceCall.start = { _, config in
        started.withValue { $0.append(config) }
        return events
      }
      $0.voiceCall.completeFunction = { id, output in answers.withValue { $0.append("\(id) \(output)") } }
      $0.openCodeClient.modelCatalog = { _, _ in .init(models: [], defaultModel: nil) }
      $0.openCodeClient.createSession = { _, directory, _ in
        calls.withValue { $0.append("create") }
        return OpenCodeSession(id: "ses_new", title: "", projectID: "p", directory: directory, updatedAt: .distantPast)
      }
      $0.openCodeClient.getSession = { _, _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "unused") }
      $0.openCodeClient.sendDeliveredPrompt = { _, id, text, _ in
        calls.withValue { $0.append("prompt \(id) \(text)") }
        return "msg_1"
      }
    }
    @Shared(.voiceEngine) var engine = .gptLive
    $engine.withLock { $0 = .rhobearOmni }
    defer { $engine.withLock { $0 = .gptLive } }
    await store.send(.start)
    continuation.yield(.connected)
    await store.receive(\.callEvent) { $0.phase = .live }
    #expect(started.value.map(\.engine) == [.rhobearOmni])
    #expect(store.state.activeRoute == .server(.rhobearOmni), "Without a key and without a computer's voice: \(server.id)")

    // The card, its stage and the reply watch change too; the card's own rules are RhoOmniAskTests'.
    store.exhaustivity = .off
    continuation.yield(.functionCall(callID: "rpc_1", name: "chats.start", arguments: .object(["message": .string("Write the invoice")])))
    await store.receive(\.rhoAsked)
    #expect(calls.value.isEmpty, "Nothing is made or sent before the tap")
    await store.send(.rhoAskAnswered(callID: "rpc_1", isYes: true))
    await store.receive(\.delegatorFinished)
    #expect(calls.value.first == "create")
    #expect(calls.value.last?.hasPrefix("prompt ses_new") == true && calls.value.last?.contains("Write the invoice") == true)
    // The room ignores a second answer to one request, and his was that it waits for the tap.
    #expect(answers.value.first?.hasPrefix("rpc_1 ") == true && answers.value.first?.contains("waiting_for_confirmation") == true)
    continuation.finish()
    await store.skipInFlightEffects(strict: false)
  }
}
