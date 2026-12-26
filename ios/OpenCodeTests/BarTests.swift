import ComposableArchitecture
import Testing
@testable import OpenCode

@MainActor
struct BarTests {
  @Test
  func theBarHoldsTwoOfThePersonsOwn() {
    #expect(BarPins.toggled("voice", in: []) == ["voice"])
    #expect(BarPins.toggled("3d", in: ["voice", "search"]) == ["search", "3d"])
    #expect(BarPins.toggled("search", in: ["search", "3d"]) == ["3d"])
  }

  @Test
  func homeShowsWhatAsksBeforeWhatIsNew() {
    func row(_ id: String, _ kind: BarRow.Kind) -> BarRow {
      BarRow(id: id, title: id, time: "", updatedAt: .now, isPinned: false, kind: kind)
    }
    let rows = [row("quiet", .quiet), row("new", .new), row("working", .working), row("asks", .needsYou), row("older", .new)]
    #expect(BarRow.waiting(rows).map(\.id) == ["asks", "new"])
    #expect(BarRow.waiting([row("quiet", .quiet)]).isEmpty)
  }

  @Test
  func aSearchReachesTheWholeFolder() {
    #expect(FolderCard.shown(part: .make, query: "", onlyChats: false).allSatisfy { $0.part == .make })
    #expect(FolderCard.shown(part: .make, query: "terminal", onlyChats: false).map(\.id) == ["terminals"])
    #expect(!FolderCard.shown(part: .yours, query: "", onlyChats: true).contains { $0.id == "terminals" })
  }

  @Test
  func backLeadsToThePageTheChatCameFrom() async {
    var state = StartFeature.State()
    state.tab = .thread
    state.cameFrom = .code
    let store = TestStore(initialState: state) { StartFeature() }
    await store.send(.backTapped) { $0.tab = .code }
  }
}

@MainActor
struct DrawnStartTests {
  private func store(_ change: (inout StartFeature.State) -> Void = { _ in }) -> TestStoreOf<StartFeature> {
    var state = StartFeature.State()
    state.usesBar = true
    state.page = .show
    change(&state)
    return TestStore(initialState: state) { StartFeature() }
  }

  @Test
  func theStepsRunAsDrawnAndEndInTheChosenWay() async {
    let store = store()
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.next) { $0.page = .choose }
    await store.send(.wayPicked(.connect)) { $0.way = .connect }
    await store.send(.next) { $0.page = .may }
    await store.send(.next) { $0.page = .say }
    await store.send(.next) { $0.page = .connect }
  }

  @Test
  func aNoFromThePhoneLeavesTheSwitchOff() async {
    let store = store { $0.page = .may }
    await store.send(.permissionTapped(.hear))
    await store.receive(\.permissionAnswered)
    #expect(store.state.allowed.isEmpty)
  }

  @Test
  func backWalksTheStepsTheOtherWay() async {
    let store = store { $0.page = .say }
    await store.send(.back) { $0.page = .may }
    await store.send(.back) { $0.page = .choose }
    await store.send(.back) { $0.page = .show }
  }
}

struct RhoOmniAskTests {
  @Test
  func sendingAndStoppingWaitForTheTapAndReadingDoesNot() {
    let send: RealtimeJSON = .object(["chat": .string("a"), "message": .string("Use the cheaper quote.")])
    #expect(RhoOmniAsk.needsYes("chats.send", arguments: send))
    #expect(RhoOmniAsk.needsYes("chats.stop", arguments: .object(["chat": .string("a")])))
    #expect(RhoOmniAsk.needsYes("chats.start", arguments: .object(["message": .string("The invoice")])))
    #expect(!RhoOmniAsk.needsYes("chats.start", arguments: .object([:])))
    #expect(!RhoOmniAsk.needsYes("chats.read", arguments: .object(["chat": .string("a")])))
    let ask = RhoOmniAsk(callID: "c", name: "chats.send", arguments: send, chat: "Roof")
    #expect(ask.title == "Send to “Roof”?")
    #expect(ask.words == "Use the cheaper quote.")
    #expect(RhoOmniChats.problem(RhoOmniAsk.waiting) == nil)
  }

  @Test @MainActor
  func aSecondAskNeverTakesTheCardAndATapAnswersOnlyItsOwn() async {
    let server = OpenCodeServer(url: "http://10.0.0.5:4096", username: "opencode", password: "p")
    let session = OpenCodeSession(id: "a", title: "Roof", projectID: "p", directory: "/roof", updatedAt: .distantPast)
    let answered = LockIsolated<[String]>([])
    let store = TestStore(initialState: VoiceFeature.State(server: server, session: session)) { VoiceFeature() } withDependencies: {
      $0.voiceCall.completeFunction = { callID, _ in answered.withValue { $0.append(callID) } }
    }
    store.exhaustivity = .off
    let first = RhoOmniAsk(callID: "1", name: "chats.stop", arguments: .object(["chat": .string("a")]), chat: "Roof")
    var second = first
    second.callID = "2"
    await store.send(.rhoAsked(first))
    await store.send(.rhoAsked(second))
    #expect(store.state.rhoAsk == first)
    await store.send(.rhoAskAnswered(callID: "2", isYes: true))
    #expect(store.state.rhoAsk == first)
    await store.send(.rhoAskAnswered(callID: "1", isYes: false))
    #expect(store.state.rhoAsk == nil)
    await store.finish()
    #expect(answered.value.sorted() == ["1", "2"])
  }
}
