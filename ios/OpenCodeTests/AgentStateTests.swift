import CoreGraphics
import Foundation
import Testing

@testable import OpenCode

struct AgentStateTests {
  private func state(
    _ name: String?, _ reason: String? = nil, until: Double? = nil,
    waits: Bool = false, runs: Bool = false, pushed: PushedSign? = nil, speaks: Bool = true
  ) -> AgentState? {
    AgentState(
      waitsForYou: waits, isRunning: runs,
      reported: name.map { ReportedState(name: $0, reason: reason, until: until) },
      pushed: pushed, speaks: speaks, now: Date(timeIntervalSince1970: 1000)
    )
  }

  @Test func whatIsNotKnownIsNeverGuessed() {
    #expect(state(nil, speaks: false) == nil)
    #expect(state(nil)?.words == "Not known")
    #expect(state("something-new")?.words == "Not known")
    #expect(state(nil)?.symbol == nil)
    #expect(state("broke-off", "something-new")?.words == "Stopped")
  }

  @Test func anOpenQuestionComesFirstThenTheRunThenTheComputersWord() {
    #expect(state("done", waits: true, runs: true) == .needsYou)
    #expect(state("done", runs: true) == .works)
    #expect(state("done") == .done)
    #expect(state("needs-you", "sign-in")?.words == "Needs you: sign in")
  }

  @Test func aRunThatWaitsForItsLimitSaysSo() {
    #expect(state("sleeps", "limit", until: 2_000_000, runs: true)?.name == .sleeps)
    #expect(state("sleeps", "limit", until: 500_000, runs: true) == .works)
  }

  @Test func aPushedBranchMakesDoneMoreExactAndNothingElse() {
    #expect(state("done", pushed: .open)?.words == "Pull request open")
    #expect(state("done", pushed: .merged)?.words == "Merged")
    #expect(state("done", pushed: .live)?.words == "Merged")
    #expect(state("done", pushed: .pushed) == .done)
    #expect(state("broke-off", "credit", pushed: .open)?.words == "Stopped: no credit")
  }

  @Test func aWaitSaysForWhatAndUntilWhen() {
    #expect(state("sleeps", "agent")?.words == "Waiting for an agent")
    #expect(state("sleeps", "timer", until: 0)?.words.hasPrefix("Waiting for a timer until ") == true)
    #expect(state("sleeps")?.words == "Waiting")
  }

  @Test func aSessionOfAnOlderOrStrangeComputerStillReads() throws {
    let strange = Data(#"{"id":"s","projectID":"p","time":{"created":1,"updated":1},"location":{"directory":"/w"},"state":7}"#.utf8)
    #expect(try JSONDecoder().decode(OpenCodeClient.SessionPayload.self, from: strange).state?.value == nil)
    let known = Data(#"{"id":"s","projectID":"p","time":{"created":1,"updated":1},"location":{"directory":"/w"},"state":{"name":"done"}}"#.utf8)
    #expect(try JSONDecoder().decode(OpenCodeClient.SessionPayload.self, from: known).state?.value == ReportedState(name: "done"))
  }

  @Test(arguments: [16.0, 24, 64]) func everyStateHasItsInkAndKnownMovements(size: Double) throws {
    let all = try #require(StateSymbolDrawings.shared)
    for name in ["done", "pr-open", "merged", "needs-you", "sleeps", "works", "broke-off"] {
      let drawing = try #require(all.drawing(name, size: size), "\(name)")
      for stroke in drawing.strokes {
        let box = StateSymbolDrawings.path(stroke.ink).boundingBoxOfPath
        #expect(!box.isNull && CGRect(x: -1, y: -1, width: all.box + 2, height: all.box + 2).contains(box), "\(name)")
        #expect(!StateSymbolDrawings.path(stroke.d).isEmpty, "\(name)")
      }
      for move in drawing.hover + (drawing.always ?? []) {
        #expect(move.kind == "redraw" || all.poses[move.kind] != nil, "\(move.kind)")
        #expect(move.strokes.allSatisfy(drawing.strokes.indices.contains))
      }
    }
    #expect(all.drawing("works", size: size)?.always?.isEmpty == false)
  }

  @Test func threeCutsAndTwoColoursOfTheirOwn() throws {
    let all = try #require(StateSymbolDrawings.shared)
    #expect([16, 20, 40].map { all.cut(size: $0) } == [.small, .middle, .big])
    #expect(Set(all.colour.keys) == ["needs-you", "broke-off"])
  }

  /// A closed outline must not swallow the one after it.
  @Test func anInkOutlineWithHolesReadsWhole() {
    let path = StateSymbolDrawings.path("M0 0L4 0L4 4ZM10 10L12 10L12 12Z")
    #expect(path.boundingBoxOfPath == CGRect(x: 0, y: 0, width: 12, height: 12))
  }
}
