import Foundation
import Testing
@testable import OpenCode

struct WorkingNowTests {
  private let start = Date(timeIntervalSince1970: 1_000)
  private func after(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

  private func call(_ name: String, _ input: [String: OpenCodeJSONValue] = [:], status: OpenCodeToolCall.Status = .running) -> OpenCodeToolCall {
    OpenCodeToolCall(callID: name, messageID: "m", name: name, status: status, input: .object(input), output: [], error: nil, metadata: [:])
  }

  @Test func aToolSaysWhatItDoesAndToWhat() {
    let said = [
      call("read", ["path": .string("/home/me/notes.md")]),
      call("webfetch", ["url": .string("https://www.example.com/a/b")]),
      call("write", ["path": .string("notes.md")]),
      call("edit", ["path": .string("src/x.ts")]),
      call("websearch", ["query": .string("best squat form")]),
      call("shell", ["command": .string("npm test\nnpm run build")]),
      call("shell", ["command": .string("npm run build --workspace packages/app")]),
      call("subagent", ["agent": .string("explore")]),
      call("todowrite"),
    ].map(WorkingNow.title(of:))
    #expect(said == [
      "Reading notes.md", "Reading example.com", "Writing notes.md", "Editing x.ts", "Searching for “best squat form”",
      "Running npm test", "Running npm run build --wor…", "Asking explore", "Todowrite",
    ])
    var writing = call("write", status: .streaming)
    writing.input = .string(##"{"path": "/a/notes.md", "content": "# Kn"##)
    #expect(WorkingNow.title(of: writing) == "Writing notes.md", "its input is still arriving")
  }

  @Test func ourOrbShowsWhatTheTurnDoes() {
    func orb(_ what: WorkingNow?, _ phase: WorkingActivity.Phase = .running, needsInput: Bool = false) -> RhoOrbState {
      WorkingActivity(
        phase: phase, needsInput: needsInput, arrival: what.map { WorkingArrival(what: $0, at: start, sawStart: true) }
      ).orb
    }
    func running(_ name: String) -> WorkingNow {
      WorkingNow.of([.tool(id: "a", call: call(name, ["path": .string("a.md")]))], thought: nil)
    }
    #expect(orb(nil) == .thinking)
    #expect(orb(.waiting) == .thinking)
    #expect(orb(.thinking(LiveThought(since: start))) == .thinking)
    #expect(orb(.answering) == .writing)
    #expect(orb(running("read")) == .searching)
    #expect(orb(running("edit")) == .tool)
    #expect(orb(running("edit"), needsInput: true) == .waiting, "a question comes before the tool that asks it")
    #expect(orb(running("edit"), .done, needsInput: true) == .done)
    #expect(orb(nil, .failed) == .failed)
  }

  @Test func theLastThingOfTheTurnIsWhatHappensNow() {
    let prompt = OpenCodeTranscriptItem.userText(id: "u", text: "hi")
    let answer = OpenCodeTranscriptItem.assistantMarkdown(id: "t", blocks: [], inProgress: true)
    let thought = LiveThought(id: "m-reasoning-0", since: start)
    #expect(WorkingNow.of([], thought: nil) == .waiting)
    #expect(WorkingNow.of([answer, prompt], thought: nil) == .waiting, "an old turn says nothing about this one")
    #expect(WorkingNow.of([prompt, answer], thought: nil) == .answering)
    #expect(WorkingNow.of([prompt, answer], thought: thought) == .thinking(thought))
    #expect(WorkingNow.of([prompt, .tool(id: "a", call: call("shell", ["command": .string("ls")]))], thought: nil) == .using("Running ls", id: "a"))
    #expect(WorkingNow.of([prompt, .tool(id: "a", call: call("read", status: .completed))], thought: nil) == .waiting)
  }

  @Test func theLineMovesAndSilenceIsSaid() {
    func line(_ what: WorkingNow, at seconds: Double, saw: Bool = true, checking: Bool = false) -> String {
      WorkingActivity(arrival: WorkingArrival(what: what, at: start, sawStart: saw), isChecking: checking).line(at: after(seconds))
    }
    #expect(line(.thinking(LiveThought(id: "m-reasoning-0", since: start, heard: after(250))), at: 252) == "Thinking, 4 min 12 s")
    #expect(line(.thinking(LiveThought(id: "m-reasoning-0", since: start, heard: after(250))), at: 280) == "No word for 30 s")
    #expect(line(.thinking(LiveThought(id: "m-reasoning-0", since: start, heard: after(250))), at: 280, checking: true) == "No word for 30 s. Checking the connection")
    #expect(line(.thinking(LiveThought(id: "m-reasoning-0", since: start)), at: 90) == "Thinking, 1 min 30 s", "a maker that sends no words is not silent")
    #expect(line(.thinking(LiveThought()), at: 90) == "Thinking")
    #expect(line(.waiting, at: 0) == "Waiting for the model")
    #expect(line(.waiting, at: 8) == "Waiting for the model, 8 s")
    #expect(line(.using("Running npm test"), at: 120) == "Running npm test, 2 min 0 s", "a long command is no silence")
    #expect(line(.using("Running npm test"), at: 120, saw: false) == "Running npm test")
    #expect(line(.answering, at: 3) == "Writing the answer")
    #expect(line(.answering, at: 31) == "No word for 31 s")
  }

  @Test func aLostConnectionIsSaidAtOnce() {
    let arrival = WorkingArrival(what: .waiting, at: start, sawStart: true)
    #expect(WorkingActivity(isHeld: true, arrival: arrival).line(at: after(9)) == "Connection lost. Trying again")
    #expect(WorkingActivity(needsInput: true, arrival: arrival).line(at: after(9)) == "Needs your input")
  }

  @Test func aThoughtCountsFromItsStartAndEndsWithWhatComesNext() {
    let began = LiveThought.after([.reasoningStarted(messageID: "m", ordinal: 0)], nil, now: start)
    #expect(began == LiveThought(id: "m-reasoning-0", since: start))
    let heard = LiveThought.after([.reasoningDelta(messageID: "m", ordinal: 0)], began, now: after(2))
    #expect(heard == LiveThought(id: "m-reasoning-0", since: start, heard: after(2)))
    #expect(LiveThought.after([.reasoningDelta(messageID: "m", ordinal: 0)], heard, now: after(2.5)) == heard, "not a new state for every word")
    #expect(LiveThought.after([.reasoningDelta(messageID: "m", ordinal: 0)], nil, now: start) == LiveThought(id: "m-reasoning-0", heard: start), "under way before we listened")
    #expect(LiveThought.after([.reasoningEnded(messageID: "m", ordinal: 0)], heard, now: after(3)) == nil)
  }

  @MainActor @Test func theSecondsOutliveScrollingAway() {
    let bridge = SessionScrollEdgeBridge()
    #expect(!bridge.workingArrival(.using("Running ls", id: "a"), now: start).sawStart)
    // The same command again is a new step with a new clock.
    #expect(bridge.workingArrival(.using("Running ls", id: "b"), now: after(5)).at == after(5))
    let waiting = bridge.workingArrival(.waiting, now: after(10))
    #expect(waiting.sawStart)
    #expect(bridge.workingArrival(.waiting, now: after(18)) == waiting)
    // New words move the moment the line measures silence from.
    _ = bridge.workingArrival(.answering, textLength: 5, now: after(20))
    #expect(bridge.workingArrival(.answering, textLength: 9, now: after(40)).at == after(40))
    #expect(bridge.workingArrival(.answering, textLength: 9, now: after(60)).at == after(40))
    #expect(SessionScrollEdgeBridge().workingArrival(.waiting, sawRunStart: true, now: start).sawStart)
  }

  @MainActor @Test func theNextRunStartsItsOwnClock() {
    let bridge = SessionScrollEdgeBridge()
    _ = bridge.workingArrival(.waiting, sawRunStart: true, now: start)
    bridge.workingRunEnded()
    #expect(bridge.workingArrival(.waiting, sawRunStart: true, now: after(70)).at == after(70))
  }
}
