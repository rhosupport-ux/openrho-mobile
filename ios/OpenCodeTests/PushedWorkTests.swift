import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
struct PushedWorkTests {
  private func read(_ json: String) throws -> PushedWork {
    try JSONDecoder().decode(PushedWork.self, from: Data(json.utf8))
  }

  private func item(_ extra: String, id: String = "ses_1", at: Int = 1) -> String {
    #"{"sessionID":"\#(id)","agent":"Rho","repo":"shop","branch":"fix-login","base":"main","folder":"/w/shop","at":\#(at),"files":4,"additions":120,"deletions":8,\#(extra)}"#
  }

  @Test(arguments: [
    (#""page":"https://github.com/x","pull":null,"live":null"#, PushedSign.pushed),
    (#""pull":{"number":1,"title":"Fix","state":"open","url":"https://github.com/x/1","checks":null,"review":"waiting"},"live":null"#, .open),
    (#""pull":{"number":1,"title":"Fix","state":"open","url":"u","checks":{"passed":3,"failed":0,"running":0},"review":"approved"},"live":null"#, .reviewed),
    (#""pull":{"number":1,"title":"Fix","state":"open","url":"u","checks":{"passed":3,"failed":0,"running":1},"review":"approved"},"live":null"#, .checksRunning),
    (#""pull":{"number":1,"title":"Fix","state":"open","url":"u","checks":{"passed":3,"failed":1,"running":1},"review":null},"live":null"#, .checksFailed),
    (#""pull":{"number":1,"title":"Fix","state":"open","url":"u","checks":{"passed":3,"failed":0,"running":1},"review":"changes_requested"},"live":null"#, .needsWork),
    (#""pull":{"number":1,"title":"Fix","state":"open","url":"u","checks":{"passed":0,"failed":1,"running":0},"review":null,"conflict":true},"live":null"#, .conflict),
    (#""pull":{"number":1,"title":"Fix","state":"draft","url":"u","checks":{"passed":0,"failed":1,"running":0},"review":null},"live":null"#, .draft),
    (#""pull":{"number":1,"title":"Fix","state":"closed","url":"u","checks":null,"review":null},"live":null"#, .closed),
    (#""pull":{"number":1,"title":"Fix","state":"merged","url":"u","checks":null,"review":null},"live":null"#, .merged),
    (#""pull":{"number":1,"title":"Fix","state":"merged","url":"u","checks":null,"review":null},"live":"""#, .live),
    (#""pull":{"number":1,"title":"Fix","state":"new-word","url":"u","checks":null,"review":null},"live":null"#, .pushed),
  ])
  func theFirstSignThatFits(extra: String, sign: PushedSign) throws {
    let work = try read(#"{"access":"ready","items":[\#(item(extra))]}"#)
    #expect(work.items.first?.sign == sign)
  }

  @Test func newestFirstAndOneUnreadableItemHidesNothing() throws {
    let work = try read(
      #"{"access":"later-word","items":[{"odd":1},\#(item(#""pull":null"#, at: 1)),\#(item(#""pull":null,"live":"http://plain.example""#, id: "ses_2", at: 2))]}"#
    )
    #expect(work.access == .notAsked)
    #expect(work.items.map(\.sessionID) == ["ses_2", "ses_1"])
    #expect(work.items.first?.site == nil)
    #expect(work.signs == ["ses_1": .pushed, "ses_2": .live])
  }

  @Test func straightToTheMainBranchAsksForNothing() throws {
    var branch = try #require(try read(#"{"access":"ready","items":[\#(item(#""page":"https://github.com/x""#))]}"#).items.first)
    #expect(!branch.isStraight)
    branch.base = "fix-login"
    #expect(branch.isStraight)
    #expect(branch.title == "Pushed straight to fix-login")
  }
}
