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

@Test func aStrangersTextTakesAwayAlwaysForToolsThatWrite() {
  var gate = ToolGate(always: ["search", "send_text"])
  #expect(!gate.mustAsk("send_text", .writes))
  gate.sawToolOutput()
  #expect(gate.mustAsk("send_text", .writes))
  #expect(!gate.mustAsk("search", .reads))
}

@Test func aNoIsNotRemembered() {
  var gate = ToolGate()
  gate.record(.no, for: "search")
  #expect(gate.mustAsk("search", .reads))
}
