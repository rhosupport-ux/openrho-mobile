import Foundation
import PhoneConnectors
import PhoneModels
import PhoneModelsBench

// phone-bench small|big asks|speed|search|call|connect <address> <question> : on a Mac, on its processor (a rented Mac's graphics chip is shared and proves nothing).
let model: BenchModel = CommandLine.arguments.contains("big") ? .big : CommandLine.arguments.contains("tiny") ? .tiny : CommandLine.arguments.contains("other") ? .other : CommandLine.arguments.contains("gemma") ? .gemma : .small
if CommandLine.arguments.contains("asks") { try await twentyAsks(model, .processor) }
if CommandLine.arguments.contains("speed") { try await speed(model, .processor) }
if CommandLine.arguments.contains("search") { try await oneSearch(model, .processor) }
if CommandLine.arguments.contains("call") { for style in CallStyle.allCases { try await call(model, .processor, style) } }
if CommandLine.arguments.contains("long") { try await longChat(model, .processor) }
if let at = CommandLine.arguments.firstIndex(of: "connect"), let address = URL(string: CommandLine.arguments[at + 1]) {
  let connector = PhoneConnector(address: address, appName: "phone-bench", appVersion: "1")
  let tools = try await connector.tools()
  for tool in tools { say("tool \(tool.name)|\(tool.effect)|\(tool.summary.prefix(80))") }
  let loaded = LoadedPhoneModel(file: try await fetch(model), engine: .processor)
  let chat = try PhoneChat(model: loaded, instructions: "You are the assistant on the person's phone. Use a tool when you need one.", tools: tools, prefill: model.prefill) { question in
    say("asked the person: \(question.tool) \(question.argumentsJSON)")
    return .yes
  }
  for try await event in chat.send(CommandLine.arguments[at + 2], temperature: 0) {
    if case .text = event { continue }
    say("\(event)")
  }
  await connector.close()
}
