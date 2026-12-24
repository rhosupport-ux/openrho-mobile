import CoreGraphics
import Foundation
import Testing

@testable import OpenCode

struct AgentStateTests {
  private func state(
    _ name: String?, _ reason: String? = nil, until: Double? = nil,
    waits: Bool = false, runs: Bool = false, pushed: PushedSign? = nil
  ) -> AgentState? {
    AgentState(
      waitsForYou: waits, isRunning: runs,
      reported: name.map { ReportedState(name: $0, reason: reason, until: until) },
      pushed: pushed, timeZone: TimeZone(identifier: "UTC")!
    )
  }

  @Test func whatIsNotKnownIsNeverGuessed() {
    #expect(state(nil) == nil)
    #expect(state(nil, pushed: .merged) == nil)
    #expect(state("something-new") == nil)
    #expect(state("broke-off", "something-new")?.words == "Stopped")
  }

  @Test func anOpenQuestionComesFirstThenTheRunThenTheComputersWord() {
    #expect(state("done", waits: true, runs: true) == .needsYou)
    #expect(state("done", runs: true) == .works)
    #expect(state("done") == .done)
    #expect(state("needs-you", "question") == .needsYou)
  }

  @Test func aPushedBranchMakesDoneMoreExactAndNothingElse() {
    #expect(state("done", pushed: .open) == .pullRequestOpen)
    #expect(state("done", pushed: .merged) == .merged)
    #expect(state("done", pushed: .live) == .merged)
    #expect(state("done", pushed: .pushed) == .done)
    #expect(state("broke-off", "credit", pushed: .open)?.words == "Stopped: no credit")
  }

  @Test func aWaitSaysForWhatAndUntilWhen() {
    #expect(state("sleeps", "agent")?.words == "Waiting for another agent")
    let words = state("sleeps", "timer", until: 0)?.words ?? ""
    #expect(words.hasPrefix("Waiting for a timer, until ") && words.contains("12:00"))
    #expect(state("sleeps")?.words == "Waiting")
  }

  @Test func aChatOfAnOlderOrStrangeComputerStillReads() throws {
    let strange = Data(#"{"id":"s","projectID":"p","time":{"created":1,"updated":1},"location":{"directory":"/w"},"state":7}"#.utf8)
    #expect(try JSONDecoder().decode(OpenCodeClient.SessionPayload.self, from: strange).state?.value == nil)
    let known = Data(#"{"id":"s","projectID":"p","time":{"created":1,"updated":1},"location":{"directory":"/w"},"state":{"name":"done"}}"#.utf8)
    #expect(try JSONDecoder().decode(OpenCodeClient.SessionPayload.self, from: known).state?.value == ReportedState(name: "done"))
  }

  @Test func everyStateHasItsDrawing() throws {
    let all = try #require(StateSymbolDrawings.shared)
    let states: [AgentState] = [.done, .pullRequestOpen, .merged, .needsYou, .sleeps(waitingFor: nil), .works, .brokeOff(why: nil)]
    for state in states {
      let drawing = try #require(all.drawing(state.symbol, size: 24), "\(state.symbol)")
      for stroke in drawing.strokes {
        let box = StateSymbolDrawings.path(stroke.d).boundingBoxOfPath
        #expect(!box.isNull && CGRect(x: -1, y: -1, width: all.box + 2, height: all.box + 2).contains(box), "\(state.symbol)")
      }
      for move in drawing.hover + (drawing.always ?? []) {
        #expect(move.kind == "redraw" || all.poses[move.kind] != nil, "\(move.kind)")
        #expect(move.strokes.allSatisfy(drawing.strokes.indices.contains))
      }
    }
    #expect(all.drawing("works", size: 24)?.always?.isEmpty == false)
  }
}
