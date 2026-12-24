import ComposableArchitecture
import Foundation
import Synchronization
import Testing
@testable import OpenCode

/// What a model thinks: from the wire to its row, live under the Working line,
/// and the setting that opens, folds or hides it.
@MainActor
struct ThoughtTests {
  private let server = OpenCodeServer(url: "http://localhost:4096", username: "opencode", password: "a")
  private let began = Date(timeIntervalSince1970: 1_000)

  private func thought(_ id: String, _ text: String = "Why not", seconds: TimeInterval? = 43, live: Bool = false) -> OpenCodeTranscriptItem {
    .thought(id: id, thought: OpenCodeThought(
      text: text, startedAt: seconds == nil ? nil : began, completedAt: seconds.map(began.addingTimeInterval), isLive: live
    ))
  }

  private func tool(_ id: String) -> OpenCodeTranscriptItem {
    .tool(id: id, call: OpenCodeToolCall(
      callID: id, name: "grep", status: .completed, input: .object([:]), output: [], error: nil, metadata: [:]
    ))
  }

  // MARK: The wire

  @Test func aReadKeepsEachThoughtInItsPlace() throws {
    let items = try OpenCodeClient.decodeTranscript(Data(#"""
    {"data":[{"id":"msg_a","type":"assistant","model":{"id":"m","providerID":"p"},"content":[
      {"type":"reasoning","text":"\nFirst this. ","time":{"created":1000000,"completed":1043000}},
      {"type":"text","text":"Half an answer."},
      {"type":"reasoning","text":"","time":{"created":1050000,"completed":1050200}},
      {"type":"reasoning","text":"","time":{"created":1060000,"completed":1064000}},
      {"type":"reasoning"},
      {"type":"text","text":"The rest."}
    ]}]}
    """#.utf8))
    // Under a second without a word, and one that never ended without a word, are nothing to show.
    #expect(items.map(\.id) == ["msg_a-reasoning-0", "msg_a-text-0", "msg_a-reasoning-2", "msg_a-text-1"])
    guard case let .thought(_, first) = items[0], case let .thought(_, silent) = items[2] else { Issue.record("no thoughts"); return }
    #expect(first.text == "First this.")
    #expect(first.title == "Thought for 43 s")
    #expect(first.model == OpenCodeModelRef(id: "m", providerID: "p", variant: nil))
    #expect(silent.title == "Thought for 4 s")
    #expect(silent.body == "This model does not share its thoughts.")
  }

  @Test func whatAThoughtIsCalled() {
    #expect(OpenCodeThought(text: "", startedAt: began, completedAt: began.addingTimeInterval(252)).title == "Thought for 4 min 12 s")
    #expect(OpenCodeThought(text: "Cut off").title == "Thought")
    #expect(OpenCodeThought(text: "**Reading the map**\n\nThen north.").headline == "Reading the map")
    #expect(OpenCodeThought(text: "").headline == nil)
  }

  // MARK: On its way

  @Test func theWordsGatherAndASecondThoughtStartsAfresh() {
    let start = ThoughtWords.after(.reasoningStarted(messageID: "m", ordinal: 0, at: began), nil)
    let one = ThoughtWords.after(.reasoningDelta(messageID: "m", ordinal: 0, delta: "Hel"), start)
    let two = ThoughtWords.after(.reasoningDelta(messageID: "m", ordinal: 0, delta: "lo"), one)
    #expect(two == ThoughtWords(id: "m-reasoning-0", startedAt: began, text: "Hello", isWhole: true))
    // The batcher's whole text wins over adding up: what it shed for load is in there.
    #expect(ThoughtWords.after(.reasoningDelta(messageID: "m", ordinal: 0, delta: "!", accumulatedText: "Hello, you!"), two)?.text == "Hello, you!")
    #expect(ThoughtWords.after(.reasoningDelta(messageID: "m", ordinal: 1, delta: "New"), two) == ThoughtWords(id: "m-reasoning-1", text: "New"))
    #expect(ThoughtWords.after(.reasoningEnded(messageID: "m", ordinal: 0), two) == nil)
  }

  @Test func aThoughtOpenedHalfWayJoinsWhatTheReadHadOfIt() {
    let heard = ThoughtWords(id: "t", text: "and then north to the old bridge")
    #expect(heard.shown(read: "First south, ") == "First south, and then north to the old bridge")
    #expect(heard.shown(read: "First south, and then north to the") == "First south, and then north to the old bridge", "the words both have come once")
    #expect(heard.shown(read: "First south, and then north to the old bridge") == "First south, and then north to the old bridge")
    #expect(ThoughtWords(id: "t", text: "lo there").shown(read: "Hel") == "Hello there", "a letter alike by chance isn't dropped")
    // Before OpenRho 2.6 a read has none of it: the dots say something is missing.
    #expect(heard.shown(read: nil) == "… and then north to the old bridge")
    #expect(ThoughtWords(id: "t").shown(read: "First south") == "First south")
  }

  private func running(_ items: [OpenCodeTranscriptItem], view: ThinkingView = .folded) -> SessionFeature.State {
    let state = SessionFeature.State(server: server, session: OpenCodeSession(
      id: "ses_1", title: "T", projectID: "prj", directory: "/w", updatedAt: began
    ), cachedItems: items, isRunning: true)
    state.$thinkingView.withLock { $0 = view }
    return state
  }

  @Test func aTapOpensTheThoughtAndItsEndFoldsItIntoARow() async {
    @Shared(.thinkingView) var view = .folded
    defer { $view.withLock { $0 = .folded } }
    let store = TestStore(initialState: running([.userText(id: "msg_u", text: "Go")])) { SessionFeature() } withDependencies: {
      $0.continuousClock = TestClock()
      $0.date = .constant(began)
    }
    store.exhaustivity = .off
    func shown() -> [OpenCodeTranscriptItem] { store.state.withThoughts(store.state.items) }

    await store.send(.thoughtTapped)
    #expect(store.state.thoughtChoice == nil, "nothing is being thought yet")
    await store.send(.contentBatch(sessionID: "ses_1", events: [
      .reasoningStarted(messageID: "msg_a", ordinal: 0, at: began), .reasoningDelta(messageID: "msg_a", ordinal: 0, delta: "Hm. "),
    ]))
    #expect(shown().map(\.id) == ["msg_u"], "folded until it is asked for")

    await store.send(.thoughtTapped)
    await store.send(.contentBatch(sessionID: "ses_1", events: [.reasoningDelta(messageID: "msg_a", ordinal: 0, delta: "Yes.")]))
    #expect(shown().last == .thought(id: "msg_a-reasoning-0", thought: OpenCodeThought(text: "Hm. Yes.", startedAt: began, isLive: true)))
    await store.send(.thoughtTapped)
    #expect(shown().map(\.id) == ["msg_u"])
    await store.send(.thoughtTapped)

    await store.send(.contentBatch(sessionID: "ses_1", events: [
      .reasoningEnded(messageID: "msg_a", ordinal: 0, text: "Hm. Yes. Go.", at: began.addingTimeInterval(43)),
    ]))
    #expect(shown().last == .thought(id: "msg_a-reasoning-0", thought: OpenCodeThought(
      text: "Hm. Yes. Go.", startedAt: began, completedAt: began.addingTimeInterval(43)
    )))
    #expect(store.state.thoughtWords == nil)
    await store.skipInFlightEffects(strict: false)
  }

  @Test func foldedShowsItsNewestWordsUntilItEnds() {
    @Shared(.thinkingView) var view = .folded
    defer { $view.withLock { $0 = .folded } }
    var state = running([.userText(id: "msg_u", text: "Go")])
    state.liveThought = LiveThought(id: "t")
    #expect(state.thoughtPeek == nil, "a model that sends no words shows none")
    state.thoughtWords = ThoughtWords(id: "t", text: "First south. ")
    #expect(state.thoughtPeek == "First south.")
    state.thoughtWords = ThoughtWords(id: "t", text: String(repeating: "word ", count: 200) + "north")
    #expect(state.thoughtPeek?.hasSuffix("word north") == true)
    #expect((state.thoughtPeek?.count ?? 0) <= 400)
    state.thoughtChoice = ThoughtChoice(run: state.workingRun.startID, isOpen: true)
    #expect(state.thoughtPeek == nil, "all of it is open")
    state.thoughtChoice = nil
    state.$thinkingView.withLock { $0 = .hidden }
    #expect(state.thoughtPeek == nil)
    state.$thinkingView.withLock { $0 = .folded }
    state.liveThought = nil
    #expect(state.thoughtPeek == nil, "it folds when it is over")
  }

  @Test func theSessionMenuTurnsThemOnAndOff() async {
    @Shared(.thinkingView) var view = .folded
    defer { $view.withLock { $0 = .folded } }
    let store = TestStore(initialState: running([.userText(id: "msg_u", text: "Go")])) { SessionFeature() }
    store.exhaustivity = .off
    await store.send(.thinkingViewChanged(.hidden))
    #expect(view == .hidden)
  }

  @Test func theSettingOpensOrHidesThem() {
    @Shared(.thinkingView) var view = .folded
    defer { $view.withLock { $0 = .folded } }
    let items = [OpenCodeTranscriptItem.userText(id: "msg_u", text: "Go"), thought("msg_a-reasoning-0"), tool("msg_a-tool-1")]
    var state = running(items, view: .open)
    state.liveThought = LiveThought(id: "msg_a-reasoning-1")
    #expect(state.withThoughts(state.items).map(\.id) == items.map(\.id) + ["msg_a-reasoning-1"])
    state.$thinkingView.withLock { $0 = .hidden }
    #expect(state.withThoughts(state.items).map(\.id) == ["msg_u", "msg_a-tool-1"])
    #expect(!state.showsLiveThought)
  }

  // From OpenRho 2.6 on a read brings the thought that is still running.
  @Test func aRunningThoughtFromAReadIsNotARowOfItsOwn() {
    var state = running([.userText(id: "msg_u", text: "Go"), thought("msg_a-reasoning-0", "First south, ", seconds: nil)])
    state.liveThought = LiveThought(id: "msg_a-reasoning-0")
    state.thoughtWords = ThoughtWords(id: "msg_a-reasoning-0", text: "then north")
    #expect(state.withThoughts(state.items).map(\.id) == ["msg_u"])
    state.thoughtChoice = ThoughtChoice(run: state.workingRun.startID, isOpen: true)
    #expect(state.withThoughts(state.items).last?.id == "msg_a-reasoning-0")
    guard case let .thought(_, shown)? = state.withThoughts(state.items).last else { Issue.record("no thought"); return }
    #expect(shown.isLive)
    #expect(shown.text == "First south, then north")
  }

  // MARK: Its row

  @Test func aThoughtJoinsTheToolsAroundItAndIsNotCountedAsOne() {
    let entries = TranscriptEntry.build(from: [thought("t1"), tool("a"), tool("b"), .assistantMarkdown(id: "answer", blocks: [])])
    #expect(entries.map(\.id) == ["group-t1", "answer"])
    #expect(TranscriptEntryView.toolGroupLabel([thought("t1"), tool("a"), tool("b")]).text == "Searched the files")
    #expect(TranscriptEntryView.toolGroupLabel([thought("t1")]).text == "Thought for 43 s")
    #expect(TranscriptEntryView.toolGroupLabel([thought("t1"), thought("t2", seconds: 30)]).text == "Thought for 1 min 13 s")
    #expect(TranscriptEntryView.toolGroupLabel([thought("t1", seconds: nil)]).text == "Thought")
    let rows = InlineToolRow.rows([thought("t1", "**Plan**\nGo"), tool("a")])
    #expect(rows.map(\.name).first == "Thought for 43 s")
    #expect(rows.first?.detail == "Plan")
  }

  @Test func theRunningThoughtStandsAloneAndASummarySaysSo() {
    let entries = TranscriptEntry.build(from: [tool("a"), thought("live", seconds: nil, live: true)], isRunning: true)
    #expect(entries.map(\.id) == ["group-a", "live"])

    let model = OpenCodeModel(modelID: "m", providerID: "p", name: "M", summarizesThoughts: true)
    let summary = OpenCodeTranscriptItem.thought(id: "t", thought: OpenCodeThought(text: "Short", completedAt: began, model: model.ref))
    guard case let .toolGroup(_, tools)? = TranscriptEntry.build(from: [summary], models: [model]).first,
          case let .thought(_, thought)? = tools.first else { Issue.record("no group"); return }
    #expect(thought.isSummary)
  }

  @Test func alwaysOpenTurnsWhatATapMeans() {
    let disclosure = TranscriptDisclosureState(haptics: .testValue)
    disclosure.tools = ["old"]
    disclosure.setOpensThoughts(true)
    #expect(disclosure.tools.isEmpty, "opened by hand while folded isn't closed now")
    disclosure.toggle(\.tools, "t", in: "e", startsOpen: true)
    #expect(disclosure.tools == ["t"], "the reader closed it")
    disclosure.toggle(\.tools, "t", in: "e", startsOpen: true)
    #expect(disclosure.tools.isEmpty)
  }

  /// A thought is never what's new: its answer is, and a hidden one has no row to stand above.
  @Test func theNewDividerWaitsForTheAnswer() {
    let items = [OpenCodeTranscriptItem.userText(id: "msg_u", text: "Go"), thought("msg_a-reasoning-0")]
    #expect(NewMessagesMark.firstUnseen(in: items, seen: ["msg_u"]) == nil)
    #expect(NewMessagesMark.firstUnseen(in: items + [tool("msg_a-tool-1")], seen: ["msg_u"]) == "msg_a-tool-1")
  }

  // MARK: The account

  private let account = RhobearAccount(token: "session", email: "ada@example.com", signedInWith: "google")

  /// A cloud holding `stored`; the first `stale` changes meet a newer version.
  private func cloud(_ stored: String?, stale: Int = 0, _ log: @escaping @Sendable (String) -> Void = { _ in }) -> RhobearAccountClient {
    let state = Mutex((view: stored, version: 7, stale: stale))
    return RhobearAccountClient { request in
      let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      let (status, answer) = state.withLock { state -> (Int, String) in
        if request.httpMethod == "PATCH" {
          let sent = (body?["settings"] as? [String: String])?["thinking"]
          log("PATCH \(body?["version"] as? Int ?? -1) \(sent ?? "-")")
          if state.stale > 0 { state.stale -= 1; state.version += 1; return (409, #"{"error":"stale_version"}"#) }
          state.view = sent
          state.version += 1
        } else {
          log("GET")
        }
        return (200, #"{"version":\#(state.version),"settings":{\#(state.view.map { #""thinking":"\#($0)""# } ?? "")}}"#)
      }
      #expect(request.url?.path() == "/v1/account/settings")
      return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
  }

  @Test func theAccountsChoiceIsReadAndAChangeIsSentOnce() async throws {
    let log = Mutex<[String]>([])
    let note: @Sendable (String) -> Void = { line in log.withLock { $0.append(line) } }
    #expect(try await cloud("open", note).syncThinking(account, unsent: nil) == .open)
    #expect(try await cloud(nil).syncThinking(account, unsent: nil) == nil)
    #expect(try await cloud("later-kind").syncThinking(account, unsent: nil) == nil, "one this app doesn't know is no choice")
    log.withLock { $0 = [] }
    #expect(try await cloud("open", stale: 1, note).syncThinking(account, unsent: .hidden) == .hidden)
    #expect(log.withLock { $0 } == ["GET", "PATCH 7 hidden", "GET", "PATCH 8 hidden"])
    await #expect(throws: RhobearAccountError(code: "stale_version", status: 409)) {
      try await cloud("open", stale: 2).syncThinking(account, unsent: .hidden)
    }
  }

  private func settings(_ client: RhobearAccountClient) -> TestStoreOf<HomeSettingsFeature> {
    TestStore(initialState: HomeSettingsFeature.State(server: server)) { HomeSettingsFeature() } withDependencies: {
      $0.rhobearAccount = client
    }
  }

  private func startingOver(_ body: () async -> Void) async {
    @Shared(.thinkingView) var view = .folded
    @Shared(.thinkingViewUnsent) var unsent = false
    @Shared(.rhobearAccount) var signedIn
    await body()
    $view.withLock { $0 = .folded }
    $unsent.withLock { $0 = false }
    $signedIn.withLock { $0 = nil }
  }

  @Test func aChoiceMadeSignedInGoesToTheAccount() async {
    await startingOver {
      @Shared(.rhobearAccount) var signedIn
      @Shared(.thinkingView) var view = .folded
      @Shared(.thinkingViewUnsent) var unsent = false
      $signedIn.withLock { $0 = account }
      let store = settings(cloud(nil))
      await store.send(.thinkingViewChanged(.open))
      // The account may have answered already.
      #expect(view == .open)
      await store.receive(.thinkingSynced(account, sent: .open, view: .open))
      #expect(view == .open && !unsent)
    }
  }

  @Test func anotherDevicesChoiceArrivesAndANewerOneHereWins() async {
    await startingOver {
      @Shared(.rhobearAccount) var signedIn
      @Shared(.thinkingView) var view = .folded
      @Shared(.thinkingViewUnsent) var unsent = false
      $signedIn.withLock { $0 = account }
      let store = settings(cloud("hidden"))
      await store.send(.thinkingSyncRequested)
      await store.receive(.thinkingSynced(account, sent: nil, view: .hidden))
      #expect(view == .hidden)

      $view.withLock { $0 = .open }
      $unsent.withLock { $0 = true }
      await store.send(.thinkingSynced(account, sent: nil, view: .hidden))
      #expect(view == .open && unsent, "chosen while the answer was on its way")
      await store.send(.thinkingSynced(RhobearAccount(token: "other"), sent: .open, view: .hidden))
      #expect(view == .open && unsent, "another account's answer")
    }
  }

  @Test func aChoiceMadeSignedOutStaysHereAndBecomesTheAccounts() async {
    await startingOver {
      @Shared(.rhobearAccount) var signedIn
      @Shared(.thinkingView) var view = .folded
      @Shared(.thinkingViewUnsent) var unsent = false
      let store = settings(cloud(nil))
      await store.send(.thinkingViewChanged(.open))
      #expect(view == .open && !unsent)
      $signedIn.withLock { $0 = account }
      await store.send(.thinkingSyncRequested)
      await store.receive(.thinkingSynced(account, sent: nil, view: nil))
      await store.receive(.thinkingSynced(account, sent: .open, view: .open))
      #expect(view == .open && !unsent)
    }
  }
}
