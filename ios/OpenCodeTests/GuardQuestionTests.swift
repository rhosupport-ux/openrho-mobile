import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
struct GuardQuestionTests {
  private static func request(_ guardJSON: String) throws -> OpenCodePermissionRequest {
    try JSONDecoder().decode(OpenCodePermissionRequest.self, from: Data("""
    {"id":"per_1","sessionID":"ses_1","action":"bash","resources":["rm -r summer"],"metadata":{"guard":\(guardJSON)}}
    """.utf8))
  }

  private static let wholeFolder = """
  {"mode":"big","asked":1798000000000,"folder":"/home/a/holiday","command":"rm -r summer","always":["folder","everywhere"],
   "findings":[{"kind":"delete","say":"delete.folder","title":"delete a whole folder","target":"/home/a/holiday/summer","count":12,
                "undo":"no","key":"k","allows":"delete in holiday","always":["folder","everywhere"]}]}
  """

  private static func server(live: Bool, level: String) -> String {
    """
    {"mode":"big","asked":1,"folder":"/w","always":["server"],
     "findings":[{"kind":"server","say":"server","title":"go in","target":"shop","user":"root","level":"\(level)","live":\(live),
                  "undo":"unknown","key":"k","allows":"ssh shop","always":["server"]}]}
    """
  }

  @Test func saysWhatWhereAndThatItIsGone() throws {
    let question = try #require(try Self.request(Self.wholeFolder).question)
    #expect(GuardWords.title(agent: "Rho", question) == "Rho wants to delete the whole folder summer")
    #expect(GuardWords.rows(question, input: nil) == [
      .init(name: "Where", text: "holiday/summer, on the computer. 12 files"),
      .init(name: "Undo", text: "No. It does not go to the Recycle Bin", warns: true),
    ])
    #expect(question.scopes(level: .look) == [.folder, .everywhere])
  }

  @Test func anUnknownSentenceUsesTheComputersOwn() throws {
    let new = Self.wholeFolder.replacing("delete.folder", with: "delete.moon")
    let question = try #require(try Self.request(new).question)
    #expect(GuardWords.title(agent: "Rho", question) == "Rho wants to delete a whole folder")
  }

  @Test func anOrdinaryPermissionIsNoBigThing() throws {
    let plain = OpenCodePermissionRequest(id: "p", sessionID: "s", action: "bash", resources: [])
    #expect(plain.question == nil)
  }

  @Test func aLiveServerIsNeverChangedUnasked() throws {
    let live = try #require(try Self.request(Self.server(live: true, level: "change")).question)
    #expect(live.askedLevel == .change)
    #expect(live.scopes(level: .change).isEmpty)
    #expect(live.scopes(level: .look) == [.server])
    #expect(GuardWords.title(agent: "Rho", live) == "Rho wants to go into shop, another computer, as an administrator")
    let quiet = try #require(try Self.request(Self.server(live: false, level: "change")).question)
    #expect(quiet.scopes(level: .change) == [.server])
  }

  @Test func theLevelGoesAlongOnlyForAnotherComputer() throws {
    let folder = try #require(try Self.request(Self.wholeFolder).question)
    #expect(GuardPick().answer(.chat, for: folder) == GuardAnswer(scope: .chat))
    let server = try #require(try Self.request(Self.server(live: false, level: "look")).question)
    #expect(GuardPick(level: .change).answer(nil, for: server) == GuardAnswer(level: .change))
  }

  @Test func alwaysIsSentOnlyWhereTheCardOffersIt() async throws {
    let sent = LockIsolated<[GuardAnswer]>([])
    var state = SessionFeature.State(
      server: .init(url: "http://127.0.0.1:4105", username: "", password: ""),
      session: .init(id: "ses_1", title: "Holiday", projectID: "proj", directory: "/home/a/holiday", updatedAt: .now),
      cachedItems: []
    )
    state.permissionRequests = [try Self.request(Self.wholeFolder)]
    let store = TestStore(initialState: state) { SessionFeature() } withDependencies: {
      $0.openCodeClient.allowGuarded = { _, _, _, _, answer in sent.withValue { $0.append(answer) } }
      $0.openCodeClient.familyPendingRequests = { _, _, _ in .init(permissions: [], forms: []) }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.requestDock(.guardAllowTapped("per_1", .always, GuardAnswer(scope: .server))))
    #expect(sent.value.isEmpty)
    await store.send(.requestDock(.guardAllowTapped("per_1", .always, GuardAnswer(scope: .folder))))
    await store.receive(\.requestResponseFinished)
    #expect(sent.value == [GuardAnswer(scope: .folder)])
  }
}
