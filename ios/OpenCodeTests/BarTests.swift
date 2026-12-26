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
