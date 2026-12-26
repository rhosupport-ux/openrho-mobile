import Foundation
import Testing
@testable import OpenCode

private func step(_ id: String, _ name: String, _ input: [String: OpenCodeJSONValue], status: OpenCodeToolCall.Status = .completed) -> OpenCodeTranscriptItem {
  .tool(id: id, call: OpenCodeToolCall(callID: id, name: name, status: status, input: .object(input), output: [], error: status == .error ? "exit 1" : nil, metadata: [:]))
}

private func lines(_ items: [OpenCodeTranscriptItem]) -> [StepLine] {
  StepLine.items(InlineToolRow.rows(items)).compactMap { if case let .step(line) = $0 { line } else { nil } }
}

struct StepLinesTests {
  @Test func theSameKindInARowFoldsIntoOneLine() {
    let folded = lines([
      step("r1", "read", ["path": .string("a/AGENTS.md")]),
      step("r2", "read", ["path": .string("index.html")]),
      step("e1", "edit", ["path": .string("index.html"), "oldString": .string("8 to 2"), "newString": .string("9 to 3")]),
      step("e2", "edit", ["path": .string("index.html"), "oldString": .string("a"), "newString": .string("b")]),
    ])
    #expect(folded.map(\.id) == ["r1", "e1"])
    #expect(folded[0].verb == "Read" && folded[0].thing == "2 files")
    #expect(folded[1].thing == "index.html ×2")
    #expect(folded[1].changed.added == 2 && folded[1].changed.removed == 2)
    #expect(folded[1].spoken == "Edit index.html ×2, done")
  }

  @Test func theStepInWorkAndAFailedOneStandAlone() {
    let alone = lines([
      step("s1", "bash", ["command": .string("npm test")], status: .error),
      step("s2", "bash", ["command": .string("npm test")]),
      step("s3", "bash", ["command": .string("npm test")], status: .running),
    ])
    #expect(alone.count == 3)
    #expect(alone[0].spoken == "Run npm test, failed")
    #expect(alone[2].spoken == "Running npm test, in progress")
  }

  @Test func theStepInWorkIsTheLastRunningTool() {
    let items = [
      step("r1", "read", ["path": .string("index.html")], status: .running),
      step("r2", "read", ["path": .string("a.md")]),
    ]
    #expect(StepLine.inWork(items)?.spoken == "Reading index.html, in progress")
    #expect(StepLine.inWork([items[1]]) == nil)
  }

  @Test func aPatchGivesOnlyItsAddedAndRemovedLines() {
    let lines = StepLine.patchLines("--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n+new\n kept")
    #expect(lines == [.init(added: false, text: "old"), .init(added: true, text: "new")])
  }
}
