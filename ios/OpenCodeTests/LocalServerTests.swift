import Foundation
import PhoneModels
import Testing
@testable import OpenCode

/// The phone answering as a server: what is written down, what a stop leaves behind, and who is asked.
nonisolated struct LocalServerTests {
  /// What the app was asked to start a chat with, each time it was asked.
  private actor Starts {
    var histories: [[PhoneMessage]] = []
    var always: [Set<String>] = []
    func add(_ history: [PhoneMessage], _ always: Set<String>) {
      histories.append(history)
      self.always.append(always)
    }
  }

  private let folder = FileManager.default.temporaryDirectory.appending(path: "local-server-" + UUID().uuidString)

  private func server(_ starts: Starts = Starts(), _ talk: @escaping @Sendable (String, @escaping PhoneChat.Ask) -> AsyncThrowingStream<PhoneChatEvent, any Error>) -> LocalServer {
    LocalServer(folder: folder) { _, history, always, ask in
      await starts.add(history, always)
      return { talk($0, ask) }
    }
  }

  private static func says(_ events: PhoneChatEvent...) -> AsyncThrowingStream<PhoneChatEvent, any Error> {
    AsyncThrowingStream { out in
      for event in events { out.yield(event) }
      out.finish()
    }
  }

  /// Waits for the first event `found` accepts. The events begin before `act` runs, so none is missed.
  private func after(_ server: LocalServer, _ act: () async throws -> Void, until found: (OpenCodeServerEvent) -> Bool) async throws {
    var events = server.events().makeAsyncIterator()
    #expect(try await events.next() == .connected)
    try await act()
    while let event = try await events.next() { if found(event) { return } }
    Issue.record("The events ended early")
  }

  private func ended(_ event: OpenCodeServerEvent) -> Bool { if case .executionEnded = event { true } else { false } }

  private func words(_ items: [OpenCodeTranscriptItem]) -> [String] {
    items.map { item in
      switch item {
      case let .userText(_, text, _): "person: \(text)"
      case let .assistantMarkdown(id, _, _): "answer \(id.split(separator: "-").last ?? "")"
      case let .tool(_, call): "\(call.name) \(call.status.rawValue)"
      case let .notice(_, text, _, _): "notice: \(text)"
      default: "other"
      }
    }
  }

  @Test func anAnswerWithAToolIsWrittenInItsOrder() async throws {
    let phone = server { _, _ in
      Self.says(.text("Let me look."), .toolStarted(name: "search", argumentsJSON: #"{"q":"zoo"}"#), .toolFinished(name: "search", output: "Closed on Monday"), .text("Let me look.On Monday."))
    }
    _ = try await phone.create("one")
    try await after(phone, { try await phone.send("When is the zoo closed?", id: "m1", to: "one") }, until: ended)
    #expect(try await words(phone.transcript("one", limit: 10)) == ["person: When is the zoo closed?", "answer 0", "search completed", "answer 1"])
    #expect(try await phone.reply(to: "m1", in: "one") == "Let me look.\n\nOn Monday.")
    #expect(await phone.isRunning("one") == false)
    #expect(try await phone.session("one").title == "When is the zoo closed?")
  }

  @Test func theSameMessageTwiceIsAnsweredOnce() async throws {
    let phone = server { text, _ in Self.says(.text(text)) }
    _ = try await phone.create("one")
    try await after(phone, { try await phone.send("Hi", id: "m1", to: "one") }, until: ended)
    try await phone.send("Hi", id: "m1", to: "one")
    #expect(try await phone.transcript("one", limit: 10).count == 2)
  }

  @Test func aChatGoesOnAfterTheAppWasClosed() async throws {
    let first = server { _, _ in Self.says(.toolStarted(name: "list_mail", argumentsJSON: "{}"), .toolFinished(name: "list_mail", output: "One mail"), .text("One mail came in.")) }
    _ = try await first.create("one/../two")
    try await after(first, { try await first.send("Any mail?", id: "m1", to: "one/../two") }, until: ended)

    let starts = Starts()
    let second = server(starts) { _, _ in Self.says(.text("From the bank.")) }
    try await after(second, { try await second.send("From whom?", id: "m2", to: "one/../two") }, until: ended)
    #expect(await starts.histories == [[.person("Any mail?"), .tool(name: "list_mail", argumentsJSON: "{}", output: "One mail"), .model("One mail came in.")]])

    try await second.delete("one/../two")
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
  }

  @Test func aStopKeepsTheWordsSoFarAndTheNextMessageStartsFromThem() async throws {
    let starts = Starts()
    let phone = server(starts) { text, _ in
      guard text == "Tell me a story" else { return Self.says(.text("Sure.")) }
      return AsyncThrowingStream { $0.yield(.text("Once upon")) }  // Never ends by itself.
    }
    _ = try await phone.create("one")
    try await after(phone, { try await phone.send("Tell me a story", id: "m1", to: "one") }) { event in
      if case let .contentBatch(_, events) = event { events.contains { if case .textDelta = $0 { true } else { false } } } else { false }
    }
    try await after(phone, { #expect(await phone.stop("one")) }, until: ended)
    #expect(try await phone.reply(to: "m1", in: "one") == "Once upon")
    try await after(phone, { try await phone.send("Shorter", id: "m2", to: "one") }, until: ended)
    #expect(await starts.histories.last == [.person("Tell me a story"), .model("Once upon")])
  }

  @Test func aToolCutShortIsShownAsStopped() async throws {
    let phone = server { _, _ in AsyncThrowingStream { $0.yield(.toolStarted(name: "search", argumentsJSON: "{}")) } }
    _ = try await phone.create("one")
    try await after(phone, { try await phone.send("Look it up", id: "m1", to: "one") }) { event in
      if case let .contentBatch(_, events) = event { events.contains { if case .toolCalled = $0 { true } else { false } } } else { false }
    }
    try await after(phone, { #expect(await phone.stop("one")) }, until: ended)
    #expect(try await words(phone.transcript("one", limit: 10)) == ["person: Look it up", "search error"])
  }

  @Test func aToolWaitsForThePersonAndAlwaysIsKeptWithTheChat() async throws {
    let phone = server { _, ask in
      AsyncThrowingStream { out in
        Task {
          let answer = await ask(ToolQuestion(tool: "search", effect: .reads, argumentsJSON: #"{"q":"zoo"}"#, strangersTextInChat: false))
          out.yield(.text("\(answer)"))
          out.finish()
        }
      }
    }
    _ = try await phone.create("one")
    try await after(phone, { try await phone.send("Search", id: "m1", to: "one") }) { $0 == .attentionChanged(askedSessionID: "one") }
    let question = try #require(await phone.openQuestions(in: ["one"]).first)
    #expect(question.action == "search")
    #expect(await phone.openQuestions(in: ["another"]).isEmpty)
    try await after(phone, { try await phone.answer(question.id, .always) }, until: ended)
    #expect(try await phone.reply(to: "m1", in: "one") == "always")
    await #expect(throws: OpenCodeClientError.self) { try await phone.answer(question.id, .once) }

    let starts = Starts()
    let reopened = server(starts) { _, _ in Self.says(.text("Yes")) }
    try await after(reopened, { try await reopened.send("Again", id: "m2", to: "one") }, until: ended)
    #expect(await starts.always == [["search"]])
  }

  @Test func aModelThatFailsSaysSoInTheChat() async throws {
    let phone = server { _, _ in AsyncThrowingStream { $0.finish(throwing: PhoneChatError.noAnswer) } }
    _ = try await phone.create("one")
    try await after(phone, { try await phone.send("Hi", id: "m1", to: "one") }, until: ended)
    #expect(try await words(phone.transcript("one", limit: 10)).last?.hasPrefix("notice: The model stopped before it answered") == true)
  }

  @Test func oneAnswerAtATimeAndLeavingTheAppSaysWhyItStopped() async throws {
    let phone = server { _, _ in AsyncThrowingStream { $0.yield(.text("Once upon")) } }  // Never ends by itself.
    _ = try await phone.create("one")
    _ = try await phone.create("two")
    try await after(phone, { try await phone.send("Tell me a story", id: "m1", to: "one") }) { event in
      if case let .contentBatch(_, events) = event { events.contains { if case .textDelta = $0 { true } else { false } } } else { false }
    }
    await #expect(throws: OpenCodeClientError.self) { try await phone.send("Hi", id: "m2", to: "two") }
    #expect(try await phone.transcript("two", limit: 10).isEmpty)
    try await after(phone, { await phone.leftTheScreen() }, until: ended)
    let said = try await words(phone.transcript("one", limit: 10))
    #expect(said.count == 3)
    #expect(said.last?.hasPrefix("notice: The answer stopped when you left the app") == true)
  }

  @Test func theAppsOwnReasonIsShownWhenNoModelCanAnswer() async throws {
    let phone = LocalServer(folder: folder) { _, _, _, _ in throw OpenCodeClientError(message: "There is no model on this iPhone.") }
    _ = try await phone.create("one")
    try await after(phone, { try await phone.send("Hi", id: "m1", to: "one") }, until: ended)
    #expect(try await words(phone.transcript("one", limit: 10)) == ["person: Hi", "notice: There is no model on this iPhone."])
  }

  /// The phone answers only for its own row; every other server is asked over the network, by the call that was meant.
  @Test func anotherServerIsNeverAnsweredByThePhone() async throws {
    var network = OpenCodeClient.testValue
    network.health = { _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "network") }
    network.searchSessions = { _, _, _ in [] }
    network.mentionSessions = { _, _, _ throws(OpenCodeClientError) in throw OpenCodeClientError(message: "mentions") }
    let client = network.answering(for: server { _, _ in Self.says(.text("Yes")) }) { OpenCodeModelCatalog(models: []) }
    let computer = OpenCodeServer(url: "http://one.test", username: "opencode", password: "")
    try await client.health(.thisPhone)
    await #expect(throws: OpenCodeClientError(message: "network")) { try await client.health(computer) }
    await #expect(throws: OpenCodeClientError(message: "mentions")) { _ = try await client.mentionSessions(computer, "", 5) }
    #expect(try await client.mentionSessions(.thisPhone, "", 5).isEmpty)
  }

  /// The form was tried on a real OpenRho (24 December 2026): it took the chat and its model went on from it.
  @Test func aChatForAComputerHasEverythingSaidAndIdentifiersOfItsOwn() async throws {
    let phone = server { _, _ in
      Self.says(.toolStarted(name: "search", argumentsJSON: #"{"q":"zoo"}"#), .toolFinished(name: "search", output: "Closed on Monday"), .text("On Monday."))
    }
    _ = try await phone.create("one")
    try await after(phone, { try await phone.send("When is the zoo closed?", id: "m1", to: "one") }, until: ended)
    try await phone.note("one", "Couldn’t hand this chat over.")
    let copy = HandOverCopy(try await phone.whole("one"), directory: "/work")
    #expect(NotificationDestination(serverKey: "key", sessionID: copy.id).isValid)
    guard case let .object(body) = copy.body, case let .array(messages)? = body["messages"], case let .object(asked)? = messages.first,
          case let .object(answered)? = messages.last, case let .array(content)? = answered["content"]
    else { Issue.record("Not the form the computer takes"); return }
    #expect(body["location"] == .object(["directory": .string("/work")]))
    #expect(messages.count == 2)  // The app's own note stays on the phone.
    #expect(asked["text"] == .string("When is the zoo closed?"))
    #expect(asked["id"] != .string("m1"))
    #expect(content.count == 2)
    #expect(content.last == .object(["type": .string("text"), "text": .string("On Monday.")]))
  }
}
