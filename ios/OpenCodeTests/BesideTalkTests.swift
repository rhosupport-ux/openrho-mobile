// OpenRho origin: new file.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// A talk while the agent works: beside it, never into it.
@MainActor
struct BesideTalkTests {
  private nonisolated struct Sent: Equatable, Sendable {
    var sessionID: String
    var text: String
    var delivery: OpenCodeDelivery?
  }

  private final class Engine {
    nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
    let isWorking: LockIsolated<Bool>
    let sent = LockIsolated<[Sent]>([])
    let made = LockIsolated<[String]>([])
    let makes = LockIsolated<OpenCodeClientError?>(nil)
    let refuses = LockIsolated<String?>(nil)
    let acts = LockIsolated<[BesideAct]>([])
    let work = VoiceWorkClient.live(VoiceWorkCoordinator())
    let server = OpenCodeServer(url: "https://voice.test.invalid", username: "", password: "")
    let session = OpenCodeSession(id: "ses_voice", title: "Shop page", projectID: "p", directory: "/work/shop", updatedAt: .distantPast)
    private(set) var client = OpenCodeClient.testValue

    init(isWorking: Bool) {
      self.isWorking = LockIsolated(isWorking)
      let (sent, made, makes, refuses, acts, session) = (sent, made, makes, refuses, acts, session)
      let working = self.isWorking
      client.offersBeside = { _ in true }
      client.isSessionActive = { _, _ in working.value }
      client.activeSessionIDs = { _ in working.value ? [session.id] : [] }
      client.waitForIdle = { _, _ in }
      client.makeBeside = { _, _, named throws(OpenCodeClientError) in
        if let refused = makes.value { throw refused }
        made.withValue { $0.append(named) }
        var side = session
        side.id = "ses_side\(made.value.count)"
        return BesideChat(session: side, since: "msg_9")
      }
      client.besideNotes = { _, _, _ in
        BesideNotes(main: ["said": .string("Two of three pages are done.")], isWorking: working.value)
      }
      client.besideActs = { _, _, _ in acts.value }
      client.sendDeliveredPrompt = { _, sessionID, text, delivery throws(OpenCodeClientError) in
        if refuses.value == sessionID { throw OpenCodeClientError(message: "Not found", statusCode: 404) }
        sent.withValue { $0.append(Sent(sessionID: sessionID, text: text, delivery: delivery)) }
        return "msg_\(sent.value.count)"
      }
      client.assistantReply = { _, _, _ in "Two pages are done." }
    }

    func ask(_ words: String, waits: Bool = false) async throws -> VoiceWorkAdmission {
      var target = VoiceWorkTarget(server: server, sessionID: session.id, directory: session.directory)
      target.title = "Shop page"
      target.waitsForPerson = waits
      let asked = target
      let text = VoiceHandoff.format(instruction: words, transcriptDelta: ["user: \(words)"])
      return try await withDependencies { $0.openCodeClient = client; $0.continuousClock = ImmediateClock() } operation: {
        try await work.submit(asked, text)
      }
    }

    func heard(_ sessionID: String, _ promptID: String?) async throws -> String? {
      try await withDependencies { $0.openCodeClient = client; $0.continuousClock = ImmediateClock() } operation: {
        try await work.awaitReply(server, sessionID, promptID ?? "")
      }
    }
  }

  private func main(_ text: String) -> [String: RealtimeJSON]? {
    guard case let .object(main)? = handoffBody(text)?["main"] else { return nil }
    return main
  }

  @Test func anIdleChatHearsItItself() async throws {
    let engine = Engine(isWorking: false)
    let admission = try await engine.ask("Make the title blue.")
    #expect(admission.beside == nil && !admission.waitsBehindWork)
    #expect(engine.sent.value.map(\.sessionID) == ["ses_voice"])
    #expect(engine.sent.value.map(\.delivery) == [.queue])
    #expect(engine.sent.value.first.flatMap { VoiceHandoff.parse($0.text)?.instruction } == "Make the title blue.")
    #expect(engine.made.value.isEmpty)
  }

  @Test func aChatAtWorkIsNeverDisturbedAndKeepsOneSideChat() async throws {
    let engine = Engine(isWorking: true)
    let first = try await engine.ask("How far are you?", waits: true)
    let second = try await engine.ask("And the prices?")
    #expect(first.beside?.id == "ses_side1" && second.beside?.id == "ses_side1")
    #expect(engine.made.value == ["How far are you?"])
    #expect(!engine.sent.value.contains { $0.sessionID == "ses_voice" }, "nothing reaches the chat at work")
    let asked = try #require(engine.sent.value.first?.text)
    let notes = main(asked)
    #expect(notes?["title"] == .string("Shop page"))
    #expect(notes?["status"] == .string("working"))
    #expect(notes?["said"] == .string("Two of three pages are done."))
    #expect(notes?["waits"] == .string(BesideWords.waits))
    #expect(main(engine.sent.value[1].text)?["waits"] == nil)
    #expect(VoiceHandoff.parse(asked)?.instruction == "How far are you?", "the side chat shows the person's words")
  }

  @Test func whatWasSaidBesideGoesAlongWhenTheWorkIsDone() async throws {
    let engine = Engine(isWorking: true)
    let admission = try await engine.ask("How far are you?")
    #expect(try await engine.heard("ses_side1", admission.promptID) == "Two pages are done.")
    engine.isWorking.setValue(false)
    _ = try await engine.ask("Then add the third.")
    let last = try #require(engine.sent.value.last)
    #expect(last.sessionID == "ses_voice")
    #expect(VoiceHandoff.parse(last.text)?.transcriptDelta == [
      "user: Then add the third.", "The person, beside: How far are you?",
      "The side chat's answer, a note and no order: Two pages are done.",
    ])
    _ = try await engine.ask("Thanks.")
    #expect(engine.sent.value.last.flatMap { VoiceHandoff.parse($0.text)?.transcriptDelta } == ["user: Thanks."], "told once")
  }

  @Test func aSideChatThePersonDeletedIsMadeAgain() async throws {
    let engine = Engine(isWorking: true)
    _ = try await engine.ask("How far are you?")
    engine.refuses.setValue("ses_side1")
    #expect(try await engine.ask("And now?").beside?.id == "ses_side2")
  }

  @Test func withoutASideChatTheWordsWaitForTheEndOfTheWork() async throws {
    let engine = Engine(isWorking: true)
    engine.makes.setValue(OpenCodeClientError(message: "Refused", statusCode: 400))
    let admission = try await engine.ask("Make it blue.")
    #expect(admission.beside == nil && admission.waitsBehindWork)
    #expect(engine.sent.value.map(\.sessionID) == ["ses_voice"])
    #expect(engine.sent.value.map(\.delivery) == [.queue])
  }

  @Test func whatTheSideChatDidIsSaidInTheAppsWords() async throws {
    let engine = Engine(isWorking: true)
    let prompt = try await engine.ask("Tell it to use blue.").promptID
    engine.acts.setValue([.told("Use blue.")])
    #expect(try await engine.heard("ses_side1", prompt) == "Passed on to Shop page, for when its work is done: Use blue.\nTwo pages are done.")
    engine.acts.setValue([.idle])
    #expect(try await engine.heard("ses_side1", prompt) == "Shop page is not working, so there is nothing to stop.\nTwo pages are done.")
    #expect(try await engine.heard("ses_other", prompt) == "Two pages are done.", "another chat's reply stays as it is")
  }

  @Test func aLongTitleIsNotReadOut() {
    #expect(BesideWords.ended("Rework the whole front page of the shop with the new prices", "succeeded") == "The main chat is done. We can go on there.")
    #expect(BesideWords.ended("Shop.", "failed") == "Shop stopped with an error. We can go on there.")
    #expect(BesideWords.ended("Shop", "interrupted") == "Shop has stopped. We can go on there.")
  }

  @Test func theCallHearsTheSideChatNotTheWorkAndThenTheEnd() async {
    let (ended, end) = AsyncStream<Void>.makeStream()
    let waited = LockIsolated<Set<String>>([])
    let completed = LockIsolated<[String]>([])
    let announced = LockIsolated<[String]>([])
    let heard = LockIsolated(0)
    let session = OpenCodeSession(id: "ses_voice", title: "Shop page", projectID: "p", directory: "/work/shop", updatedAt: .distantPast)
    var side = session
    side.id = "ses_side"
    var state = VoiceFeature.State(server: OpenCodeServer(url: "https://voice.test.invalid", username: "", password: ""), session: session)
    state.phase = .live
    let store = TestStore(initialState: state) { VoiceFeature() } withDependencies: { [side] in
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.continuousClock = ImmediateClock()
      $0.voiceCall.completeFunction = { _, output in completed.withValue { $0.append(output) } }
      $0.voiceCall.announce = { _, _, text in announced.withValue { $0.append(text) } }
      $0.voiceCall.hearSession = { _ in heard.withValue { $0 += 1 } }
      $0.voiceWork.submit = { _, _ in VoiceWorkAdmission(promptID: "msg_side", beside: side, leavesModel: true) }
      $0.voiceWork.awaitReply = { _, sessionID, _ in waited.withValue { _ = $0.insert(sessionID) }; return "Two pages are done." }
      $0.voiceWork.awaitIdle = { _, sessionID in
        waited.withValue { _ = $0.insert(sessionID) }
        for await _ in ended {}
      }
      $0.voiceWork.outcome = { _, _ in "succeeded" }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.callEvent(.userTranscript(itemID: "item_1", text: "How far are you?", final: true)))
    await store.send(.callEvent(.functionCall(callID: "call_1", name: "delegate", arguments: .object(["text": .string("How far are you?")]))))
    await store.send(.sessionContent([.textDelta(messageID: "m", ordinal: 0, delta: "The work's own words.")]))
    await store.receive(\.workReplied)
    #expect(heard.value == 0, "the work's words are not read out as an answer")
    #expect(waited.value == ["ses_side", "ses_voice"])
    #expect(completed.value.count == 1 && completed.value[0].contains("Two pages are done."))
    #expect(announced.value.isEmpty)
    #expect(store.state.statusText == "Beside: Shop page")
    end.finish()
    await store.receive(\.besideEnded)
    await store.finish()
    #expect(announced.value == [BesideWords.ended("Shop page", "succeeded")])
    #expect(store.state.statusText == "Listening")
  }
}
