import AnyLanguageModel
import Foundation

/// A tool the app hands in: one MCP tool, or one of the app's own. The schema is the tool's JSON Schema as the server sent it.
public struct PhoneTool: Sendable {
  public enum Effect: Sendable { case reads, writes }

  public let name: String
  public let summary: String
  public let schema: Data
  /// `.writes` for anything that sends, buys, changes or deletes. When the server doesn't say, use `.writes`.
  public let effect: Effect
  public let run: @Sendable (_ argumentsJSON: String) async throws -> String

  public init(name: String, summary: String, schema: Data, effect: Effect, run: @escaping @Sendable (String) async throws -> String) {
    self.name = name
    self.summary = summary
    self.schema = schema
    self.effect = effect
    self.run = run
  }
}

/// What the person said about one call.
public enum ToolAnswer: Sendable, Equatable { case yes, always, no }

public struct ToolQuestion: Sendable, Equatable {
  public let tool: String
  public let effect: PhoneTool.Effect
  public let argumentsJSON: String
  /// True while text written by a stranger (a mail, a web page) is in this chat.
  public let strangersTextInChat: Bool

  public init(tool: String, effect: PhoneTool.Effect, argumentsJSON: String, strangersTextInChat: Bool) {
    self.tool = tool
    self.effect = effect
    self.argumentsJSON = argumentsJSON
    self.strangersTextInChat = strangersTextInChat
  }
}

/// The rule for asking, kept apart from any model so it can be tested by itself.
///
/// Every tool asks until the person says "always". While a stranger's text is in the chat, "always" does not
/// count: a mail can't use yesterday's yes. Not even for a tool that only reads, since what it is asked
/// goes out to the connector, and could carry this chat's words with it.
public struct ToolGate: Sendable, Equatable {
  private(set) var always: Set<String> = []
  public private(set) var strangersTextInChat = false

  /// - Parameter history: a reopened chat still holds the strangers' texts its tools brought back.
  public init(always: Set<String> = [], history: [PhoneMessage] = []) {
    self.always = always
    strangersTextInChat = history.contains { if case .tool = $0 { true } else { false } }
  }

  public func mustAsk(_ tool: String, _ effect: PhoneTool.Effect) -> Bool {
    !always.contains(tool) || strangersTextInChat
  }

  public mutating func record(_ answer: ToolAnswer, for tool: String) {
    if answer == .always { always.insert(tool) }
  }

  /// Everything a tool brings back was written outside this chat.
  public mutating func sawToolOutput() { strangersTextInChat = true }
}

struct ToolBridge: Tool {
  typealias Arguments = GeneratedContent
  typealias Output = String

  let tool: PhoneTool
  let parameters: GenerationSchema
  var name: String { tool.name }
  var description: String { tool.summary }

  init(_ tool: PhoneTool) throws {
    self.tool = tool
    parameters = try JSONDecoder().decode(GenerationSchema.self, from: tool.schema)
  }

  func call(arguments: GeneratedContent) async throws -> String {
    try await tool.run(arguments.jsonString)
  }
}
