import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// The thumbs under an answer: what stays on the phone, what goes to RHOBEAR, and Try Again.
@MainActor
struct AnswerVoteTests {
  private let open = AnswerVoteFeature.State(
    id: "msg_2", answer: "Paris.\nIt is in France.", model: .init(id: "glm-5.3", name: "GLM 5.3")
  )

  private func client(_ requests: LockIsolated<[URLRequest]>, status: @escaping @Sendable (Int) -> Int = { _ in 200 }) -> RhobearAccountClient {
    RhobearAccountClient { request in
      let count = requests.withValue { $0.append(request); return $0.count }
      return (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: status(count), httpVersion: nil, headerFields: nil)!)
    }
  }

  private func sent(_ requests: LockIsolated<[URLRequest]>) -> [[String: String?]] {
    requests.value.map { request in
      let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
      return body.mapValues { $0 as? String }
    }
  }

  private func session(answeredBy provider: String) -> SessionFeature.State {
    var session = SessionFeatureTests().testSession()
    session.model = OpenCodeModelRef(id: "glm-5.3", providerID: provider)
    return SessionFeatureTests().makeState(session: session)
  }

  private func vote(_ vote: AnswerVote, _ text: String = "Paris.") -> SessionFeature.Action {
    .voteTapped(entryID: "reply-end-msg_2", text: text, vote: vote)
  }

  @Test
  func aThumbUpStaysAndTheSameThumbTakesItBack() async {
    let requests = LockIsolated<[URLRequest]>([])
    let store = TestStore(initialState: session(answeredBy: AnswerNote.provider)) {
      SessionFeature()
    } withDependencies: {
      $0.rhobearAccount = client(requests)
    }
    @Shared(.rhobearAccount) var account
    @Shared(.answerVotes) var votes
    $account.withLock { $0 = RhobearAccount(token: "session") }
    await store.send(vote(.up))
    #expect(votes == ["msg_2": .up])
    #expect(store.state.answerVote == nil, "up asks nothing")
    await store.finish()
    await store.send(vote(.up))
    #expect(votes.isEmpty)
    await store.finish()
    #expect(sent(requests) == [["model": "glm-5.3", "thumb": "up"], ["model": "glm-5.3", "thumb": nil as String?]])
    #expect(requests.value.allSatisfy { $0.url?.path == "/v1/models/feedback" && $0.value(forHTTPHeaderField: "Authorization") == "Bearer session" })
  }

  @Test
  func aThumbDownAsksWhyEachTimeAndCountsOnce() async {
    let requests = LockIsolated<[URLRequest]>([])
    let store = TestStore(initialState: session(answeredBy: AnswerNote.provider)) {
      SessionFeature()
    } withDependencies: {
      $0.rhobearAccount = client(requests)
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    @Shared(.rhobearAccount) var account
    @Shared(.answerVotes) var votes
    $account.withLock { $0 = RhobearAccount(token: "session") }
    await store.send(vote(.down))
    #expect(store.state.answerVote?.answer == "Paris.")
    #expect(store.state.answerVote?.model?.id == "glm-5.3")
    #expect(store.state.presentsOverSession)
    await store.send(.answerVote(.dismiss))
    await store.send(vote(.down))
    #expect(store.state.answerVote != nil)
    #expect(votes == ["msg_2": .down])
    await store.finish()
    #expect(sent(requests) == [["model": "glm-5.3", "thumb": "down"]])
  }

  @Test(arguments: [("anthropic", true), (AnswerNote.provider, false)])
  func anotherMakersModelOrNoAccountSendsNothing(provider: String, signedIn: Bool) async {
    let requests = LockIsolated<[URLRequest]>([])
    let store = TestStore(initialState: session(answeredBy: provider)) {
      SessionFeature()
    } withDependencies: {
      $0.rhobearAccount = client(requests)
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    @Shared(.rhobearAccount) var account
    $account.withLock { $0 = signedIn ? RhobearAccount(token: "session") : nil }
    await store.send(vote(.down))
    #expect(store.state.answerVote != nil)
    #expect(store.state.answerVote?.model == nil)
    #expect(store.state.answerVote?.canSend == false)
    await store.finish()
    #expect(requests.value.isEmpty)
  }

  @Test
  func theAnswerGoesAlongOnlyWhenSwitchedOnAndAFailureKeepsTheWords() async {
    let requests = LockIsolated<[URLRequest]>([])
    let store = TestStore(initialState: open) {
      AnswerVoteFeature()
    } withDependencies: {
      $0.rhobearAccount = client(requests) { $0 == 1 ? 503 : 200 }
    }
    @Shared(.rhobearAccount) var account
    $account.withLock { $0 = RhobearAccount(token: "session") }
    await store.send(.sendTapped)
    await store.send(.reasonChanged("Wrong city.")) { $0.reason = "Wrong city." }
    await store.send(.sendTapped) { $0.sending = .underway }
    await store.receive(.sendFinished(arrived: false)) { $0.sending = .failed }
    await store.send(.includeChanged(true)) { $0.includesAnswer = true }
    await store.send(.sendTapped) { $0.sending = .underway }
    await store.receive(.sendFinished(arrived: true)) { $0.sending = .sent }
    await store.send(.sendTapped)
    #expect(sent(requests).map { $0["text"] } == ["Wrong city.", "Wrong city.\n\nThe answer:\nParis.\nIt is in France."])
    #expect(sent(requests).allSatisfy { $0["kind"] == "feedback" && $0["model"] == "glm-5.3" })
  }

  @Test
  func anAnswerTooLongToSendIsLeftOut() {
    var long = AnswerVoteFeature.State(id: "msg_2", answer: String(repeating: "a", count: AnswerNote.limit), model: open.model)
    long.reason = "Wrong."
    long.includesAnswer = true
    #expect(!long.answerFits)
    #expect(long.note == "Wrong.")
  }

  @Test
  func tryAgainAsksTheChatAndWaitsForARun() async {
    let sent = LockIsolated<[String]>([])
    var initial = session(answeredBy: "p")
    var sheet = open
    sheet.reason = "Wrong city."
    initial.answerVote = sheet
    let store = TestStore(initialState: initial) {
      SessionFeature()
    } withDependencies: {
      $0.openCodeClient.sendPrompt = { _, _, text, _, _, _, delivery in sent.withValue { $0.append("\(delivery): \(text)") } }
      $0.openCodeClient.waitForIdle = { _, _ in }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.answerVote(.presented(.tryAgainTapped)))
    #expect(store.state.answerVote == nil)
    await store.finish()
    #expect(sent.value == ["queue: Please try that answer again.\n\n> Paris.\n\nWrong city."])
  }
}
