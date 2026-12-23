import Foundation
import PhoneConnectors
import Testing

@Test(.timeLimit(.minutes(1))) func anAddressWithoutAServerIsAnErrorEachTime() async {
  let connector = PhoneConnector(address: URL(string: "http://127.0.0.1:9/mcp")!, appName: "test", appVersion: "1")
  await #expect(throws: (any Error).self) { _ = try await connector.tools() }
  await #expect(throws: (any Error).self) { _ = try await connector.tools() }
}
