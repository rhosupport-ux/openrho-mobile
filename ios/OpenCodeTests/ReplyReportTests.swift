import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Report This Reply: what leaves the phone, and the sheet that shows it first.
@MainActor
struct ReplyReportTests {
  private let report = ReplyReport(reason: .hate, reply: "A rude reply.", model: "GLM 5.3 Flash", note: " It insulted me. ")
  private let open = ReplyReportFeature.State(id: "msg_2", reply: "A rude reply.", model: "GLM 5.3 Flash")

  private func client(
    _ status: Int, _ body: String, recording requests: LockIsolated<[URLRequest]> = LockIsolated([])
  ) -> RhobearAccountClient {
    RhobearAccountClient { request in
      requests.withValue { $0.append(request) }
      return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
  }

  private let accepted = #"{"reference":"RB-20261223-ABCDEFGH","acknowledged":false}"#

  /// The sheet shows the line as it leaves the phone: trimmed, and without a file pasted into it.
  @Test
  func theLineShownIsTheLineSent() {
    #expect(ReplyReport.sentNote("  \n ") == nil)
    let note = " Look: data:image/png;base64,AAAA "
    #expect(ReplyReport.sentNote(note) == "Look: [file left out]")
    let sent = ReplyReport(reason: .hate, reply: "A rude reply.", model: nil, note: note).description
    #expect(sent.contains("Added by the person: Look: [file left out]\n"))
  }

  @Test
  func aReportNeedsNoAccountAndSaysOnlyWhatThePersonSaw() async throws {
    let requests = LockIsolated<[URLRequest]>([])
    #expect(try await client(201, accepted, recording: requests).report(report) == "RB-20261223-ABCDEFGH")
    let request = try #require(requests.value.first)
    #expect(requests.value.count == 1)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://api.rhobear.ai/v1/safety/reports")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let sent = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: sent) as? [String: Any])
    #expect(Set(body.keys) == ["category", "target", "description", "good_faith", "accurate"])
    #expect(body["category"] as? String == "other")
    #expect(body["good_faith"] as? Bool == true)
    #expect(body["description"] as? String == "Reason: hate or harassment\nModel: GLM 5.3 Flash\nAdded by the person: It insulted me.\n\nThe reply:\nA rude reply.")
  }

  @Test
  func aMinorIsUrgentAndEverythingElseIsNot() {
    #expect(ReplyReport.Reason.allCases.filter { $0.category == "ai_sexual_minor" } == [.sexualMinor])
    #expect(Set(ReplyReport.Reason.allCases.map(\.category)) == ["ai_sexual_minor", "other"])
  }

  @Test
  func aLongReplyIsCutWhereThePersonCanSeeItAndFitsTheServersLimit() {
    var long = report
    long.reply = String(repeating: "👩‍👩‍👧", count: 2000)
    long.note = String(repeating: "n", count: 2000)
    long.model = String(repeating: "m", count: 300)
    #expect(long.description.utf16.count <= 5000)
    #expect(long.sentReply.hasSuffix("👩‍👩‍👧\n[…]"), "never half a character")
    #expect(long.description.hasSuffix(long.sentReply))
    #expect(report.sentReply == "A rude reply.")
  }

  @Test
  func aFileInsideTheReplyNeverGoesAlong() {
    var picture = report
    picture.reply = "See ![](DATA:image/png;base64,AAAA) and data:text/plain;base64,QQ=="
    picture.note = "data:image/png"
    picture.model = nil
    // The server's own rule (rhobear-builds cloud/src/safety/reports.mjs, FILE_PATTERN).
    #expect(picture.description.range(of: #"data:[^,\s]*;base64,|data:image/"#, options: [.regularExpression, .caseInsensitive]) == nil)
    #expect(!picture.description.contains("Model:"))
    #expect(picture.sentReply == "See ![]([file left out]) and [file left out]")
    #expect(!picture.description.contains("AAAA") && !picture.description.contains("QQ=="), "nor its contents")
  }

  @Test
  func theReplysButtonOpensAReportAndNothingIsSentYet() async {
    let requests = LockIsolated<[URLRequest]>([])
    var session = SessionFeatureTests().testSession()
    session.model = OpenCodeModelRef(id: "model-new", providerID: "p")
    let initial = SessionFeatureTests().makeState(session: session)
    let store = TestStore(initialState: initial) {
      SessionFeature()
    } withDependencies: {
      $0.rhobearAccount = client(201, accepted, recording: requests)
    }
    await store.send(.reportReplyTapped(entryID: "reply-end-msg_2", text: "First.\n\nSecond.")) {
      $0.replyReport = ReplyReportFeature.State(id: "msg_2", reply: "First.\n\nSecond.", model: initial.modelName(ofReply: "msg_2"))
    }
    #expect(store.state.replyReport?.model != nil)
    #expect(store.state.presentsOverSession)
    #expect(requests.value.isEmpty)
    await store.send(.replyReport(.dismiss)) { $0.replyReport = nil }
    await store.send(.reportReplyTapped(entryID: "reply-end-msg_2", text: ""))
    await store.finish()
  }

  @Test
  func theModelNamedIsTheOneThatWroteTheReply() {
    let old = OpenCodeModelRef(id: "model-old", providerID: "p")
    let new = OpenCodeModelRef(id: "model-new", providerID: "p")
    let next = OpenCodeModelRef(id: "model-next", providerID: "p")
    var session = SessionFeatureTests().testSession()
    session.model = new
    var state = SessionFeatureTests().makeState(session: session)
    state.items = [
      .assistantMarkdown(id: "msg_1", blocks: []),
      .modelSwitch(id: "msg_2", model: new, previous: old),
      .assistantMarkdown(id: "msg_3", blocks: []),
    ]
    state.currentModel = next
    state.pendingModel = next
    #expect(state.modelName(ofReply: "msg_1") == state.modelName(of: old))
    #expect(state.modelName(ofReply: "msg_3") == state.modelName(of: new), "not the one picked for the next message")
    state.session?.model = nil
    #expect(state.modelName(ofReply: "msg_3") == nil, "unknown is not guessed")
    #expect(Set([old, new, next].map { state.modelName(of: $0) }).count == 3)
  }

  @Test
  func aReportNeedsAReasonThenSendsOnceWhatIsShown() async {
    let requests = LockIsolated<[URLRequest]>([])
    let store = TestStore(initialState: open) {
      ReplyReportFeature()
    } withDependencies: {
      $0.rhobearAccount = client(201, accepted, recording: requests)
    }
    await store.send(.sendTapped)
    #expect(requests.value.isEmpty, "no reason yet")
    await store.send(.reasonPicked(.hate)) { $0.reason = .hate }
    await store.send(.noteChanged("It insulted me.")) { $0.note = "It insulted me." }
    await store.send(.sendTapped) { $0.isSending = true }
    await store.receive(.sent("RB-20261223-ABCDEFGH")) {
      $0.isSending = false
      $0.reference = "RB-20261223-ABCDEFGH"
    }
    await store.send(.sendTapped)
    #expect(requests.value.count == 1, "sent once")
  }

  @Test
  func aSentReportArrivesEvenWhenItsSheetGoesAway() async {
    let started = AsyncStream<Void>.makeStream()
    let answer = AsyncStream<Void>.makeStream()
    let arrived = AsyncStream<Bool>.makeStream()
    let body = accepted
    var sheet = open
    sheet.reason = .hate
    var initial = SessionFeatureTests().makeState(session: SessionFeatureTests().testSession())
    initial.replyReport = sheet
    let store = TestStore(initialState: initial) {
      SessionFeature()
    } withDependencies: {
      $0.rhobearAccount = RhobearAccountClient { request in
        started.continuation.yield()
        for await _ in answer.stream { break }
        arrived.continuation.yield(!Task.isCancelled)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!)
      }
    }
    await store.send(.replyReport(.presented(.sendTapped))) { $0.replyReport?.isSending = true }
    for await _ in started.stream { break }
    await store.send(.replyReport(.dismiss)) { $0.replyReport = nil }
    answer.continuation.yield()
    for await finished in arrived.stream {
      #expect(finished)
      break
    }
    await store.finish()
  }

  @Test
  func aFailedReportSaysSoKeepsTheWordsAndCanBeSentAgain() async {
    var initial = open
    initial.reason = .dangerous
    initial.note = "Mine."
    let store = TestStore(initialState: initial) {
      ReplyReportFeature()
    } withDependencies: {
      $0.rhobearAccount = client(503, #"{"error":"store_unavailable"}"#)
    }
    await store.send(.sendTapped) { $0.isSending = true }
    await store.receive(.sendFailed) {
      $0.isSending = false
      $0.failed = true
    }
    #expect(store.state.note == "Mine.")
    #expect(store.state.canSend)
  }
}
