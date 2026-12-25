import Testing
@testable import PhoneModels

@Test func everyToolAsksUntilThePersonSaysAlways() {
  var gate = ToolGate()
  #expect(gate.mustAsk("search", .reads))
  gate.record(.yes, for: "search")
  #expect(gate.mustAsk("search", .reads))
  gate.record(.always, for: "search")
  #expect(!gate.mustAsk("search", .reads))
  #expect(gate.mustAsk("send_text", .writes))
}

@Test func aStrangersTextTakesAwayAlwaysForEveryTool() {
  var gate = ToolGate(always: ["search", "send_text"])
  #expect(!gate.mustAsk("send_text", .writes))
  #expect(!gate.mustAsk("search", .reads))
  gate.sawToolOutput()
  #expect(gate.mustAsk("send_text", .writes))
  #expect(gate.mustAsk("search", .reads), "What a search asks for leaves the phone too")
}

@Test func aNoIsNotRemembered() {
  var gate = ToolGate()
  gate.record(.no, for: "search")
  #expect(gate.mustAsk("search", .reads))
}

@Test func aReopenedChatStillKnowsItHoldsAStrangersText() {
  let plain = ToolGate(always: ["send_text"], history: [.person("Hi"), .model("Hello")])
  #expect(!plain.mustAsk("send_text", .writes))
  let read = ToolGate(always: ["send_text"], history: [.person("Any mail?"), .tool(name: "list_mail", argumentsJSON: "{}", output: "Pay now"), .model("One mail")])
  #expect(read.mustAsk("send_text", .writes))
}
