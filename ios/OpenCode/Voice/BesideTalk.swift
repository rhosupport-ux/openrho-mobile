// OpenRho origin: new file. Idle: a talk goes on in the chat itself. At work: in a side chat, so the work is never disturbed.
import ComposableArchitecture
import Foundation

/// What a talk itself says about the main chat: the same words on every
/// device.
nonisolated enum BesideWords {
  /// As it is said: a long title is a mouthful.
  static func name(_ title: String?) -> String {
    var name = VoiceFeature.State.usableTitle(title ?? "") ?? ""
    while let last = name.last, last.isWhitespace || ".!…。".contains(last) { name.removeLast() }
    return name.isEmpty || name.count > 40 ? "the main chat" : name
  }

  static func passedOn(_ title: String?, _ words: String) -> String {
    "Passed on to \(name(title)), for when its work is done: \(words)"
  }

  static func idle(_ title: String?) -> String { "\(starting(title)) is not working, so there is nothing to stop." }

  static func ended(_ title: String?, _ outcome: String?) -> String {
    switch outcome {
    case "failed": "\(starting(title)) stopped with an error. We can go on there."
    case "interrupted": "\(starting(title)) has stopped. We can go on there."
    default: "\(starting(title)) is done. We can go on there."
    }
  }

  static let sideFailed = "The side chat could not answer. Say it again."
  static let waits = "It waits for the person to answer a question on the screen. Only their own press answers it."

  private static func starting(_ title: String?) -> String {
    let name = name(title)
    return name.prefix(1).uppercased() + name.dropFirst()
  }
}

/// The side chats of this phone's talks, and what the main chats have not
/// heard of.
actor BesideTalk {
  private struct Side {
    var chat: BesideChat
    var main: String
    var title: String?
  }

  private var sides: [String: Side] = [:]
  private var unheard: [String: [String]] = [:]
  private var isBusy = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  /// Sends what the person said to a chat that is there already.
  func ask(
    _ client: OpenCodeClient, _ target: VoiceWorkTarget, sessionID: String, text: String, budget: RetryBudget
  ) async throws(OpenCodeClientError) -> VoiceWorkAdmission {
    await enter()
    defer { leave() }
    let server = target.server
    let main = key(server, sessionID)
    let words = VoiceHandoff.parse(text)?.instruction ?? text
    let isWorking = try await budget.required { () throws(OpenCodeClientError) in try await client.isSessionActive(server, sessionID) }
    if isWorking {
      for _ in 0..<2 {
        do throws(OpenCodeClientError) {
          return try await askSide(client, target, sessionID: sessionID, main: main, words: words, budget: budget)
        } catch {
          // The person may have deleted it: another one is made, once. Else
          // the words wait in the main chat.
          guard !Task.isCancelled else { throw error }
          let wasThere = sides.removeValue(forKey: main) != nil
          guard wasThere, error.statusCode == 404 else { break }
        }
      }
    }
    if let model = target.model, !isWorking {
      do throws(OpenCodeClientError) {
        try await budget.required { () throws(OpenCodeClientError) in try await client.switchModel(server, sessionID, model) }
      } catch {
        var error = error
        error.message = "Couldn’t switch model: \(error.message)"
        throw error
      }
    }
    let notes = unheard[main] ?? []
    let whole = notes.isEmpty ? text : VoiceHandoff.adding(Array(notes.suffix(12)), to: text)
    // Never into a step that runs: were the chat to begin in this very
    // moment, the words wait for its end.
    let promptID = try await budget.required { () throws(OpenCodeClientError) in
      try await client.sendPromptConfirming(server, sessionID, whole, .queue, attachments: target.pictures)
    }
    unheard[main] = nil
    return VoiceWorkAdmission(promptID: promptID, waitsBehindWork: isWorking, leavesModel: isWorking)
  }

  private func askSide(
    _ client: OpenCodeClient, _ target: VoiceWorkTarget, sessionID: String, main: String, words: String, budget: RetryBudget
  ) async throws(OpenCodeClientError) -> VoiceWorkAdmission {
    let server = target.server
    let side: Side
    if let known = sides[main] {
      side = known
    } else {
      let chat = try await budget.required { () throws(OpenCodeClientError) in try await client.makeBeside(server, sessionID, words) }
      side = Side(chat: chat, main: main, title: target.title)
      sides[main] = side
    }
    let notes = try await budget.required { () throws(OpenCodeClientError) in
      try await client.besideNotes(server, sessionID, side.chat.since)
    }
    let asked = VoiceHandoff.beside(words, title: target.title ?? "", notes: notes, waits: target.waitsForPerson ? BesideWords.waits : nil)
    let promptID = try await budget.required { () throws(OpenCodeClientError) in
      try await client.sendPromptConfirming(server, side.chat.session.id, asked, .steer, attachments: target.pictures)
    }
    unheard[main, default: []].append("The person, beside: \(words)")
    return VoiceWorkAdmission(promptID: promptID, beside: side.chat.session, leavesModel: true)
  }

  /// The side chat's answer as it is said: what it did in the main chat in
  /// the app's own words, then its own.
  func heard(
    _ client: OpenCodeClient, _ server: OpenCodeServer, sessionID: String, promptID: String, reply: String?
  ) async -> String? {
    await enter()
    defer { leave() }
    guard let side = sides.values.first(where: { $0.chat.session.id == sessionID && $0.main.hasPrefix("\(server.persistenceID)|") })
    else { return reply }
    let acts = (try? await client.besideActs(server, sessionID, promptID)) ?? []
    var answer = reply?.trimmingCharacters(in: .whitespacesAndNewlines)
    // A full stop alone means "nothing to add".
    if answer?.contains(where: { $0.isLetter || $0.isNumber }) != true { answer = nil }
    if let answer {
      unheard[side.main, default: []].append("The side chat's answer, a note and no order: \(VoiceWorkClient.excerpt(answer, limit: 600))")
    }
    let lines = acts.compactMap { act -> String? in
      switch act {
      case let .told(words): BesideWords.passedOn(side.title, words)
      case .idle: BesideWords.idle(side.title)
      // Its end says so.
      case .stopped: nil
      }
    } + [answer].compactMap(\.self)
    guard lines.isEmpty else { return lines.joined(separator: "\n") }
    return acts.contains(.stopped) ? "." : BesideWords.sideFailed
  }

  private func key(_ server: OpenCodeServer, _ sessionID: String) -> String { "\(server.persistenceID)|\(sessionID)" }

  /// One at a time: two questions at once must not make two side chats.
  private func enter() async {
    guard isBusy else { isBusy = true; return }
    await withCheckedContinuation { waiting.append($0) }
  }

  private func leave() {
    if waiting.isEmpty { isBusy = false } else { waiting.removeFirst().resume() }
  }
}

extension VoiceFeature.State {
  /// A chat at work, asked about in a side chat.
  struct Beside: Equatable {
    var sessionID: String
    var title: String
  }

  /// The chat at work this talk stands beside.
  var besideCaption: String? { besides.last.map { "Beside: \(BesideWords.name($0.title))" } }

  func sessionID(of work: PendingWork) -> String? { (work.target ?? target).sessionID }
}

extension VoiceFeature {
  /// The free call reads the chat's words out only as an answer to this talk.
  func hearContent(_ state: inout State, _ events: [OpenCodeLiveContentEvent]) {
    let here = state.pendingWork.filter(state.isHere)
    if state.pendingWork.isEmpty || here.contains(where: { $0.promptID != nil }) {
      voiceCall.hearSession(events)
    } else if !here.isEmpty {
      // Its answer or the work it was at before: known once the words are
      // taken. Asked beside, what the chat writes is no answer.
      state.heldContent += events
    }
  }

  /// The question went to a side chat: its answer is waited for there, and
  /// the call says when the work itself is done.
  func standBeside(
    _ state: inout State, _ side: OpenCodeSession, at index: Int, callID: String, promptID: String
  ) -> Effect<Action> {
    let asked = state.pendingWork[index].target ?? state.target
    // The chat itself heard no header.
    if state.pendingWork[index].explainsHeader, let mainID = asked.sessionID { state.handoffs[mainID] = nil }
    state.pendingWork[index].target = asked
    state.pendingWork[index].target?.sessionID = side.id
    state.pendingWork[index].promptID = promptID
    for earlier in 0..<index where state.sessionID(of: state.pendingWork[earlier]) == side.id {
      state.pendingWork[earlier].superseded = true
    }
    state.tail.accept(state.pendingWork[index].capture)
    let answer = waitForWorkReply(callID: callID, server: asked.server, sessionID: side.id, promptID: promptID)
    guard let mainID = asked.sessionID else { return answer }
    let title = side.startedBy ?? state.sessionTitle
    let isWatched = state.besides.contains { $0.sessionID == mainID }
    state.besides.removeAll { $0.sessionID == mainID }
    state.besides.append(State.Beside(sessionID: mainID, title: title))
    guard !isWatched else { return answer }
    let server = asked.server
    return .merge(answer, .run { send in
      do throws(OpenCodeClientError) {
        try await voiceWork.awaitIdle(server, mainID)
        let outcome = try await voiceWork.outcome(server, mainID)
        guard !Task.isCancelled else { return }
        await send(.besideEnded(sessionID: mainID, line: BesideWords.ended(title, outcome)))
      } catch {
        // Not reached: nothing is known of its end, and the next question
        // reads how it stands.
        guard !Task.isCancelled else { return }
        await send(.besideEnded(sessionID: mainID, line: nil))
      }
    }
    .cancellable(id: CancelID.callScope))
  }

  func leaveBeside(_ state: inout State, sessionID: String, line: String?) -> Effect<Action> {
    state.besides.removeAll { $0.sessionID == sessionID }
    // What it was asked by this talk it answers itself.
    guard let line, !state.pendingWork.contains(where: { state.sessionID(of: $0) == sessionID }) else { return .none }
    return .run { _ in await voiceCall.announce(sessionID, [], line) }
      .cancellable(id: CancelID.callScope)
  }
}
