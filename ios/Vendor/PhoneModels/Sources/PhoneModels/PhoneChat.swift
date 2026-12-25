import AnyLanguageModel
import Foundation

public enum PhoneChatEvent: Sendable, Equatable {
  /// The whole answer so far.
  case text(String)
  case toolStarted(name: String, argumentsJSON: String)
  case toolFinished(name: String, output: String)
  case toolRefused(name: String)
  case finished(PhoneChatUsage)
}

public struct PhoneChatUsage: Sendable, Equatable {
  public var tokensIn = 0
  /// How much of `tokensIn` was still known from the message before. The rest had to be read again.
  public var tokensReused = 0
  public var tokensOut = 0
  public var secondsToFirstWord = 0.0
  public var seconds = 0.0
  public init() {}
}

public enum PhoneChatError: Error, Equatable {
  /// The model ended without a word. Small models sometimes begin a tool call and stop before closing it; the library drops such a call silently.
  case noAnswer
  /// This model can’t ask before it uses a tool, so it may not have any.
  case noTools
}

/// One earlier step of a chat that goes on after the app was closed.
public enum PhoneMessage: Sendable, Equatable {
  case person(String)
  case model(String)
  case tool(name: String, argumentsJSON: String, output: String)

  var entries: [Transcript.Entry] {
    switch self {
    case let .person(text): return [.prompt(.init(segments: [.text(.init(content: text))]))]
    case let .model(text): return [.response(.init(assetIDs: [], segments: [.text(.init(content: text))]))]
    case let .tool(name, argumentsJSON, output):
      guard let arguments = try? GeneratedContent(json: argumentsJSON) else { return [] }
      let id = UUID().uuidString
      return [
        .toolCalls(.init([.init(id: id, toolName: name, arguments: arguments)])),
        .toolOutput(.init(id: id, toolName: name, segments: [.text(.init(content: output))])),
      ]
    }
  }
}

/// A model file loaded into memory. One at a time: load the next one only after the last reference to this one is gone.
public final class LoadedPhoneModel: Sendable {
  public enum Engine: Sendable {
    case graphics
    /// For work in the background, where iOS refuses the graphics chip.
    case processor
  }

  let model: any LanguageModel
  let window: UInt32
  let threads: Int32
  /// Apple's model runs its own tool loop, so nobody could be asked first: it gets no tools.
  public let takesTools: Bool

  /// Apple's own model; nil where the phone has none, or has it turned off.
  public static func apple() -> LoadedPhoneModel? {
    #if canImport(FoundationModels)
      if #available(iOS 26, macOS 26, *), SystemLanguageModel.default.isAvailable { return LoadedPhoneModel(apple: .default) }
    #endif
    return nil
  }

  #if canImport(FoundationModels)
    @available(iOS 26, macOS 26, *)
    private init(apple: SystemLanguageModel) {
      model = apple
      window = 4096
      threads = 1
      takesTools = false
    }
  #endif

  public init(file: URL, engine: Engine = .graphics, window: UInt32 = 8192, threads: Int32? = nil) {
    // Without this, quitting the app with a model in memory ends in a crash report (seen in our first phone app, 1.0 build 21).
    setenv("GGML_METAL_NO_RESIDENCY", "1", 1)
    #if targetEnvironment(simulator)
      let layers: Int32 = 0
    #else
      let layers: Int32 = engine == .graphics ? -1 : 0
    #endif
    model = LlamaLanguageModel(modelPath: file.path, gpuLayers: layers)
    self.window = window
    takesTools = true
    self.threads = threads ?? Int32(max(2, min(4, ProcessInfo.processInfo.processorCount - 2)))
  }

  func options(temperature: Double, prefill: String?) -> GenerationOptions {
    // The library stops an answer after 100 tokens unless told otherwise. The window is the only end we accept.
    guard takesTools else { return GenerationOptions(temperature: temperature) }
    var options = GenerationOptions(temperature: temperature, maximumResponseTokens: Int(window))
    // It also stops after 8 rounds of tools. The person has a stop button; we set no limit.
    options.maximumToolRounds = .max
    options[custom: LlamaLanguageModel.self] = .init(contextSize: window, batchSize: 512, threads: threads, assistantPrefill: prefill)
    return options
  }
}

/// One conversation with a model on the phone.
public actor PhoneChat {
  public typealias Ask = @Sendable (ToolQuestion) async -> ToolAnswer

  private let loaded: LoadedPhoneModel
  private let session: LanguageModelSession
  private let gatekeeper: Gatekeeper
  private let prefill: String?

  /// - Parameter prefill: text the answer starts from; for models that think unless told not to, an empty thought.
  /// - Parameter history: what was said and what tools brought back before, oldest first.
  public init(model: LoadedPhoneModel, instructions: String, history: [PhoneMessage] = [], tools: [PhoneTool] = [], always: Set<String> = [], prefill: String? = nil, ask: @escaping Ask) throws {
    guard tools.isEmpty || model.takesTools else { throw PhoneChatError.noTools }
    loaded = model
    self.prefill = prefill
    gatekeeper = Gatekeeper(tools: tools, gate: ToolGate(always: always, history: history), ask: ask)
    let bridges = try tools.map(ToolBridge.init)
    let opening = Transcript.Instructions(segments: [.text(.init(content: instructions))], toolDefinitions: bridges.map { .init(tool: $0) })
    session = LanguageModelSession(model: model.model, tools: bridges, transcript: Transcript(entries: [.instructions(opening)] + history.flatMap(\.entries)))
    session.toolExecutionDelegate = gatekeeper
  }

  public nonisolated func send(_ text: String, temperature: Double = 0.7) -> AsyncThrowingStream<PhoneChatEvent, any Error> {
    AsyncThrowingStream { continuation in
      let task = Task {
        do {
          try await self.run(text, temperature: temperature, into: continuation)
          continuation.finish()
        } catch { continuation.finish(throwing: error) }
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  private func run(_ text: String, temperature: Double, into out: AsyncThrowingStream<PhoneChatEvent, any Error>.Continuation) async throws {
    await gatekeeper.report(to: out)
    let before = session.usage
    let clock = ContinuousClock()
    let start = clock.now
    var usage = PhoneChatUsage()
    var last = ""
    for try await snapshot in session.streamResponse(to: text, options: loaded.options(temperature: temperature, prefill: prefill)) {
      try Task.checkCancellation()
      if usage.secondsToFirstWord == 0, !snapshot.content.isEmpty { usage.secondsToFirstWord = (clock.now - start).inSeconds }
      last = snapshot.content
      out.yield(.text(last))
    }
    guard last.contains(where: { !$0.isWhitespace }) else { throw PhoneChatError.noAnswer }
    usage.seconds = (clock.now - start).inSeconds
    usage.tokensIn = session.usage.input.totalTokenCount - before.input.totalTokenCount
    usage.tokensReused = session.usage.input.cachedTokenCount - before.input.cachedTokenCount
    usage.tokensOut = session.usage.output.totalTokenCount - before.output.totalTokenCount
    out.yield(.finished(usage))
  }
}

private actor Gatekeeper: ToolExecutionDelegate {
  private let effects: [String: PhoneTool.Effect]
  private let ask: PhoneChat.Ask
  private var gate: ToolGate
  private var out: AsyncThrowingStream<PhoneChatEvent, any Error>.Continuation?

  init(tools: [PhoneTool], gate: ToolGate, ask: @escaping PhoneChat.Ask) {
    effects = Dictionary(tools.map { ($0.name, $0.effect) }, uniquingKeysWith: { first, _ in first })
    self.gate = gate
    self.ask = ask
  }

  func report(to out: AsyncThrowingStream<PhoneChatEvent, any Error>.Continuation) { self.out = out }

  func didGenerateToolCalls(_ toolCalls: [Transcript.ToolCall], in session: LanguageModelSession) async {}

  func toolCallDecision(for toolCall: Transcript.ToolCall, in session: LanguageModelSession) async -> ToolExecutionDecision {
    let name = toolCall.toolName
    let arguments = toolCall.arguments.jsonString
    guard let effect = effects[name] else {
      return .provideOutput([.text(.init(content: "There is no tool called \(name)."))])
    }
    if gate.mustAsk(name, effect) {
      let question = ToolQuestion(tool: name, effect: effect, argumentsJSON: arguments, strangersTextInChat: gate.strangersTextInChat)
      let answer = await ask(question)
      gate.record(answer, for: name)
      if answer == .no {
        out?.yield(.toolRefused(name: name))
        return .provideOutput([.text(.init(content: "The person said no to this tool. Answer without it."))])
      }
    }
    out?.yield(.toolStarted(name: name, argumentsJSON: arguments))
    return .execute
  }

  func didExecuteToolCall(_ toolCall: Transcript.ToolCall, output: Transcript.ToolOutput, in session: LanguageModelSession) async {
    gate.sawToolOutput()
    out?.yield(.toolFinished(name: toolCall.toolName, output: output.segments.map(\.description).joined(separator: "\n")))
  }

  func didFailToolCall(_ toolCall: Transcript.ToolCall, error: any Error, in session: LanguageModelSession) async {
    out?.yield(.toolFinished(name: toolCall.toolName, output: "Couldn’t run \(toolCall.toolName)."))
  }
}

extension Duration {
  var inSeconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
