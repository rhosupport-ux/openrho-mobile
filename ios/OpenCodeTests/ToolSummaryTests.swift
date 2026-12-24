import Foundation
import Testing
@testable import OpenCode

struct ToolSummaryWordsTests {
  private func call(_ name: String, _ input: [String: String] = [:]) -> OpenCodeToolCall {
    OpenCodeToolCall(
      callID: UUID().uuidString, name: name, status: .completed, input: .object(input.mapValues { .string($0) }),
      output: [], error: nil, metadata: [:]
    )
  }

  @Test func itSaysWhatWasDone() {
    #expect(ToolSummary.of([call("websearch", ["query": "trains"])]) == "Searched the web")
    #expect(ToolSummary.of([call("rhobear-search_web_search"), call("websearch")]) == "Searched the web")
    #expect(ToolSummary.of((1...6).map { call("webfetch", ["url": "https://example.com/\($0)"]) }) == "Read 6 pages")
    #expect(ToolSummary.of([call("webfetch", ["url": "https://www.example.com/a"])]) == "Read example.com")
    #expect(ToolSummary.of([call("read", ["path": "/w/notes.md"])]) == "Read notes.md")
    #expect(ToolSummary.of([call("read", ["path": "/w/a.md"]), call("read", ["filePath": "/w/b.md"])]) == "Read 2 files")
    #expect(ToolSummary.of([call("edit", ["path": "/w/a.md"]), call("write", ["path": "/w/a.md"])]) == "Changed a.md", "one file, changed twice")
    #expect(ToolSummary.of([call("bash")]) == "Ran a command")
    #expect(ToolSummary.of([call("shell"), call("bash")]) == "Ran 2 commands")
    #expect(ToolSummary.of([call("opencode_image_edit")]) == "Used Image edit")
    #expect(ToolSummary.of([call("weather"), call("weather")]) == "Used Weather 2 times")
  }

  @Test func inTheOrderItHappenedAndNeverTooLong() {
    #expect(ToolSummary.of([call("websearch"), call("webfetch"), call("websearch")]) == "Searched the web, read a page")
    #expect(ToolSummary.of([call("grep"), call("read"), call("bash"), call("edit")]) == "Searched the files, read a file, and more")
  }
}
