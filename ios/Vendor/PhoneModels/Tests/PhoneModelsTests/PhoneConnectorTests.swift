import Foundation
import PhoneConnectors
import PhoneModels
import Testing

@Test(.timeLimit(.minutes(1))) func anAddressWithoutAServerIsAnErrorEachTime() async {
  let connector = PhoneConnector(address: URL(string: "http://127.0.0.1:9/mcp")!, appName: "test", appVersion: "1")
  await #expect(throws: PhoneConnectorError.noAnswer) { _ = try await connector.tools() }
  await #expect(throws: PhoneConnectorError.noAnswer) { _ = try await connector.tools() }
}

@Test func onlyOurOwnServerIsBelievedWhenItSaysAToolOnlyReads() {
  let address = URL(string: "https://connector.test/mcp")!
  let looks = PhoneConnectorTool(name: "look", summary: "Looks", schema: Data("{}".utf8), onlyReads: true)
  let sends = PhoneConnectorTool(name: "send", summary: "Sends", schema: Data("{}".utf8), onlyReads: false)
  let ours = PhoneConnector(address: address, appName: "test", appVersion: "1", trusted: true)
  let theirs = PhoneConnector(address: address, appName: "test", appVersion: "1")
  #expect(ours.tool(looks).effect == .reads)
  #expect(ours.tool(sends).effect == .writes)
  #expect(theirs.tool(looks).effect == .writes)
  #expect(theirs.tool(looks, as: "look_2").name == "look_2")
}

/// Asked for by hand (`PHONE_CONNECTOR_LIVE=1`): our own connector, without a sign-in and with one the person closes.
@Test(.enabled(if: ProcessInfo.processInfo.environment["PHONE_CONNECTOR_LIVE"] != nil), .timeLimit(.minutes(2)))
func ourServerAsksForASignIn() async throws {
  let address = URL(string: "https://api.rhobear.ai/mcp")!
  let inAChat = PhoneConnector(address: address, appName: "test", appVersion: "1", signIn: PhoneSignIn(keptAs: "test", page: nil))
  await #expect(throws: PhoneConnectorError.signInNeeded) { _ = try await inAChat.list() }
  let shown = Shown()
  let onThePage = PhoneConnector(address: address, appName: "OpenRho test", appVersion: "1", signIn: PhoneSignIn(
    keptAs: "test", returnsTo: URL(string: "http://127.0.0.1:49152/return")!
  ) { page, _ in
    await shown.set(page)
    throw CancellationError()
  })
  await #expect(throws: PhoneConnectorError.signInClosed) { _ = try await onThePage.list() }
  let page = try #require(await shown.page)
  #expect(page.host == "api.rhobear.ai")
  #expect(page.query?.contains("code_challenge_method=S256") == true)
}

private actor Shown {
  private(set) var page: URL?
  func set(_ page: URL) { self.page = page }
}
