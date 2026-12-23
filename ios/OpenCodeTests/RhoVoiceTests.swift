// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// RHOBEAR Omni: catalog decoding, session negotiation, error honesty, and
/// availability gating (`docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md` §8).
@MainActor
@Suite(.serialized)
struct RhoVoiceTests {
  private func preserveSettings() -> () -> Void {
    @Shared(.rhoVoiceCredential) var credential
    @Shared(.rhoVoiceCatalogAnswer) var answer
    @Shared(.rhoVoiceEntitlement) var entitlement
    @Shared(.rhoVoiceUsage) var usage
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    let old = (credential, answer, entitlement, usage, epoch)
    return {
      @Shared(.rhoVoiceCredential) var credential
      @Shared(.rhoVoiceCatalogAnswer) var answer
      @Shared(.rhoVoiceEntitlement) var entitlement
      @Shared(.rhoVoiceUsage) var usage
      @Shared(.rhoVoiceReadinessEpoch) var epoch
      $credential.withLock { $0 = old.0 }
      $answer.withLock { $0 = old.1 }
      $entitlement.withLock { $0 = old.2 }
      $usage.withLock { $0 = old.3 }
      $epoch.withLock { $0 = old.4 }
    }
  }

  private func configure(gateway: String = "https://voice.rhobear.example", token: String? = "rba-test") {
    @Shared(.rhoVoiceCredential) var credential
    $credential.withLock { $0 = RhoVoiceCredential(gateway: gateway, token: token) }
  }

  private nonisolated func http(_ status: Int, url: URL) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
  }

  // MARK: Availability (the only readiness source)

  @Test func unconfiguredWithoutGatewayOrToken() {
    let restore = preserveSettings(); defer { restore() }
    configure(gateway: "", token: "rba-test")
    #expect(RhoVoiceAvailability.resolve(gateway: "", token: "rba-test", answer: nil) == .unconfigured)
    #expect(RhoVoiceAvailability.resolve(gateway: "https://g.example", token: nil, answer: nil) == .unconfigured)
    #expect(RhoVoiceAvailability.resolve(gateway: "https://g.example", token: "  ", answer: nil) == .unconfigured)
  }

  @Test func configuredChecksThenReadyOrUnavailable() {
    #expect(RhoVoiceAvailability.resolve(gateway: "https://g.example", token: "t", answer: nil) == .checking)
    #expect(RhoVoiceAvailability.resolve(gateway: "https://g.example", token: "t", answer: .noAnswer).isReady == false)
    // A bare gateway without catalog routes still admits sessions.
    #expect(RhoVoiceAvailability.resolve(gateway: "https://g.example", token: "t", answer: .unsupported) == .ready)
    #expect(RhoVoiceAvailability.resolve(gateway: "https://g.example", token: "t", answer: .listed(.empty)) == .ready)
    #expect(RhoVoiceAvailability.resolve(gateway: "https://g.example", token: "t", answer: .unauthorized).isReady == false)
  }

  @Test func gatewayURLMustBeHTTPS() {
    #expect(rhoVoiceGatewayURL("") == nil)
    #expect(rhoVoiceGatewayURL("  ") == nil)
    #expect(rhoVoiceGatewayURL("ftp://voice.example") == nil)
    #expect(rhoVoiceGatewayURL("http://voice.example") == nil)
    #expect(rhoVoiceGatewayURL("not a url") == nil)
    #expect(rhoVoiceGatewayURL("https://voice.rhobear.example")?.host() == "voice.rhobear.example")
    #expect(RhoVoiceConfiguration(gateway: "http://voice.example", token: "secret") == nil)
    #expect(RhoVoiceConfiguration(gateway: "https://voice.example", token: " ") == nil)
  }

  @Test func failedCredentialWriteFailsClosedAndNeverPersistsAMixedPair() async {
    let shouldFail = LockIsolated(false)
    let storage = KeychainStorage.inMemory(beforeWrite: {
      if shouldFail.value { throw KeychainStorage.Error.writeFailed }
    })
    await withDependencies {
      $0.keychainStorage = storage
    } operation: {
      @Shared(.rhoVoiceCredential) var credential
      $credential.withLock { $0 = RhoVoiceCredential(gateway: "https://old.example", token: "old-secret") }
      let state = RhoVoiceSettingsFeature.State()
      let store = TestStore(initialState: state) { RhoVoiceSettingsFeature() }
      store.exhaustivity = .off(showSkippedAssertions: false)
      shouldFail.withValue { $0 = true }

      await store.send(.gatewayEdited("https://new.example"))
      #expect(store.state.credential == .empty)
      #expect(RhoVoiceConfiguration.current() == nil)

      // A cold relaunch can see only the last complete record, never the new
      // origin paired with the old token.
      let persisted = storage.data(for: "rhobear-voice-credential")
        .flatMap { try? JSONDecoder().decode(RhoVoiceCredential.self, from: $0) }
      #expect(persisted == RhoVoiceCredential(gateway: "https://old.example", token: "old-secret"))
      let relaunched = persisted.flatMap { RhoVoiceConfiguration(gateway: $0.gateway, token: $0.token) }
      #expect(relaunched?.baseURL.host() == "old.example")
      #expect(relaunched?.token == "old-secret")
      await store.finish()
    }
  }

  @Test func concurrentConfigurationReadsNeverMixOriginAndToken() async {
    await withDependencies {
      $0.keychainStorage = .inMemory()
    } operation: {
      @Shared(.rhoVoiceCredential) var credential
      let first = RhoVoiceCredential(gateway: "https://one.example", token: "one")
      let second = RhoVoiceCredential(gateway: "https://two.example", token: "two")
      $credential.withLock { $0 = first }
      let invalid = LockIsolated(0)
      await withTaskGroup(of: Void.self) { group in
        group.addTask {
          for index in 0..<500 {
            @Shared(.rhoVoiceCredential) var credential
            $credential.withLock { $0 = index.isMultiple(of: 2) ? first : second }
          }
        }
        for _ in 0..<4 {
          group.addTask {
            for _ in 0..<500 {
              guard let configuration = RhoVoiceConfiguration.current() else { continue }
              if configuration.gateway == "https://one.example", configuration.token != "one" {
                invalid.withValue { $0 += 1 }
              }
              if configuration.gateway == "https://two.example", configuration.token != "two" {
                invalid.withValue { $0 += 1 }
              }
            }
          }
        }
      }
      #expect(invalid.value == 0)
    }
  }

  // MARK: Catalog decoding

  @Test func catalogDecodesDocumentedEnvelope() {
    let data = Data(#"{"engines":[{"id":"rhobear-omni","title":"Rho Omni","models":[{"id":"deepseek-v4-flash","title":"DeepSeek V4 Flash","tier":"standard"}]}]}"#.utf8)
    let engines = RhoVoiceCatalogCodec.decodeModels(from: data)
    #expect(engines?.first?.id == "rhobear-omni")
    #expect(engines?.first?.displayTitle == "Rho Omni")
    #expect(engines?.first?.models?.first?.id == "deepseek-v4-flash")
  }

  @Test func catalogDecodesFlatAndBareShapes() {
    let flat = Data(#"{"models":[{"id":"m1"}]}"#.utf8)
    #expect(RhoVoiceCatalogCodec.decodeModels(from: flat)?.first?.models?.first?.id == "m1")
    let bare = Data(#"[{"id":"m2"}]"#.utf8)
    #expect(RhoVoiceCatalogCodec.decodeModels(from: bare)?.first?.models?.first?.id == "m2")
    let voices = Data(#"{"voices":[{"id":"rhea","title":"Rhea"}]}"#.utf8)
    #expect(RhoVoiceCatalogCodec.decodeVoices(from: voices)?.first?.displayTitle == "Rhea")
    #expect(RhoVoiceCatalogCodec.decodeModels(from: Data("garbage".utf8)) == nil)
  }

  @Test func malformedAndMixedCatalogResponsesNeverBecomeReady() async {
    let configuration = RhoVoiceConfiguration(gateway: "https://voice.example", token: "secret")!
    var client = RhoVoiceClient.makeLive { request in
      (Data("not-json".utf8), self.http(200, url: request.url!))
    }
    #expect(await client.catalog(configuration) == .noAnswer)

    client = RhoVoiceClient.makeLive { request in
      if request.url?.path() == "/v1/voice/models" {
        return (Data(#"{"engines":[{"id":"rho"}]}"#.utf8), self.http(200, url: request.url!))
      }
      return (Data(), self.http(503, url: request.url!))
    }
    #expect(await client.catalog(configuration) == .noAnswer)

    client = RhoVoiceClient.makeLive { request in
      let data = if request.url?.path() == "/v1/voice/models" {
        Data(#"{"models":[]}"#.utf8)
      } else {
        Data(#"{"voices":[]}"#.utf8)
      }
      return (data, self.http(200, url: request.url!))
    }
    let empty = await client.catalog(configuration)
    #expect(empty.catalog?.engines?.first?.models?.isEmpty == true)
    #expect(empty.catalog?.voices?.isEmpty == true)
  }

  @Test func identifiedEngineChildrenNeverFallBackToBareModels() {
    let malformed = Data(#"[{"id":"engine","models":"bad"}]"#.utf8)
    #expect(RhoVoiceCatalogCodec.decodeModels(from: malformed) == nil)
    let mixed = Data(#"[{"id":"engine","models":"bad"},{"id":"bare-model"}]"#.utf8)
    #expect(RhoVoiceCatalogCodec.decodeModels(from: mixed) == nil)
  }

  @Test func selectionReconciliationRequiresTheRelevantListedRoute() {
    let voicesOnly = RhoVoiceCatalogAnswer.listed(RhoVoiceCatalog(engines: nil, voices: []))
    #expect(RhoVoiceReadiness.reconciledSelections(
      answer: voicesOnly, model: "saved-model", voice: "saved-voice"
    ) == (model: "saved-model", voice: ""))
    let modelsOnly = RhoVoiceCatalogAnswer.listed(RhoVoiceCatalog(engines: [], voices: nil))
    #expect(RhoVoiceReadiness.reconciledSelections(
      answer: modelsOnly, model: "saved-model", voice: "saved-voice"
    ) == (model: "", voice: "saved-voice"))
    for answer in [RhoVoiceCatalogAnswer.unsupported, .noAnswer] {
      #expect(RhoVoiceReadiness.reconciledSelections(
        answer: answer, model: "saved-model", voice: "saved-voice"
      ) == (model: "saved-model", voice: "saved-voice"))
    }
  }

  @Test func endSessionChecksHTTPStatusAndTransport() async {
    let configuration = RhoVoiceConfiguration(gateway: "https://voice.example", token: "secret")!
    for (status, expected) in [(204, true), (404, true), (500, false)] {
      let client = RhoVoiceClient.makeLive { request in
        (Data(), self.http(status, url: request.url!))
      }
      #expect(await client.endSession(configuration, "grant-1") == expected)
    }
    let offline = RhoVoiceClient.makeLive { _ in throw URLError(.notConnectedToInternet) }
    #expect(await offline.endSession(configuration, "grant-1") == false)
  }

  @Test func invalidUsageIsUnknownInsteadOfEntitled() async {
    let configuration = RhoVoiceConfiguration(gateway: "https://voice.example", token: "secret")!
    let client = RhoVoiceClient.makeLive { request in
      (Data(#"{"unexpected":true}"#.utf8), self.http(200, url: request.url!))
    }
    #expect(await client.entitlement(configuration) == .unknown)
    await #expect(throws: RhoVoiceError.invalidResponse) { try await client.usage(configuration) }
  }

  // MARK: Session grant decoding

  @Test func grantDecodesDocumentedWebSocketEnvelope() throws {
    let data = Data(#"{"session":{"id":"vs_1","expires_at":2000000000},"transport":{"type":"websocket","url":"wss://voice.rhobear.example/v1/rt","token":"ephemeral"}}"#.utf8)
    let grant = try RhoVoiceSessionCodec.decodeGrant(from: data, now: Date(timeIntervalSince1970: 0))
    #expect(grant.sessionID == "vs_1")
    #expect(grant.transport == .websocket(
      url: URL(string: "wss://voice.rhobear.example/v1/rt")!,
      token: "ephemeral",
      expiresAt: Date(timeIntervalSince1970: 2_000_000_000)
    ))
  }

  /// Today's rhobear-voice gateway answers a flat LiveKit shape; the client
  /// decodes it honestly as the unsupported native transport.
  @Test func grantDecodesFlatLiveKitAnswer() throws {
    let data = Data(#"{"url":"wss://livekit.example","token":"lk","room":"room-1","tier":"premium","expires_in":"3600"}"#.utf8)
    let grant = try RhoVoiceSessionCodec.decodeGrant(from: data, now: Date(timeIntervalSince1970: 100))
    #expect(grant.sessionID == "room-1")
    #expect(grant.transport == .liveKit(
      url: URL(string: "wss://livekit.example")!,
      token: "lk",
      room: "room-1",
      expiresAt: Date(timeIntervalSince1970: 3700)
    ))
  }

  @Test func grantRejectsUnknownTransportAndGarbage() {
    let unknown = Data(#"{"session":{"id":"vs_1"},"transport":{"type":"carrier-pigeon"}}"#.utf8)
    #expect(throws: RhoVoiceError.unsupportedTransport) { try RhoVoiceSessionCodec.decodeGrant(from: unknown) }
    #expect(throws: RhoVoiceError.invalidResponse) { try RhoVoiceSessionCodec.decodeGrant(from: Data("nope".utf8)) }
    #expect(throws: RhoVoiceError.invalidResponse) {
      try RhoVoiceSessionCodec.decodeGrant(from: Data(#"{"session":{"id":"vs_1"},"transport":{"type":"websocket"}}"#.utf8))
    }
  }

  // MARK: Error honesty

  @Test func httpErrorsMapToHonestStates() {
    #expect(RhoVoiceError.fromHTTPResponse(statusCode: 401, data: Data()) == .signInRequired)
    #expect(RhoVoiceError.fromHTTPResponse(statusCode: 403, data: Data()) == .signInRequired)
    #expect(RhoVoiceError.fromHTTPResponse(statusCode: 404, data: Data()) == .unsupported)
    let limited = RhoVoiceError.fromHTTPResponse(statusCode: 429, data: Data(#"{"message":"Top up to keep talking."}"#.utf8))
    #expect(limited == .limited(message: "Top up to keep talking."))
    let rejected = RhoVoiceError.fromHTTPResponse(statusCode: 500, data: Data())
    #expect(rejected == .rejected(status: 500, message: "Couldn’t start voice (HTTP 500)."))
  }

  // MARK: Client over an injected transport

  @Test func createSessionSendsBearerAndDecodesGrant() async throws {
    let restore = preserveSettings(); defer { restore() }
    configure()
    let requests = LockIsolated<[URLRequest]>([])
    let client = RhoVoiceClient.makeLive { request in
      requests.withValue { $0.append(request) }
      let data = Data(#"{"session":{"id":"vs_9"},"transport":{"type":"websocket","url":"wss://rt.example","token":"eph"}}"#.utf8)
      return (data, self.http(200, url: request.url!))
    }
    let grant = try await client.createSession(RhoVoiceConfiguration.current()!, RhoVoiceSessionRequest(
      engine: "rhobear-omni", brain: "openrho-session", model: "m1", voice: "rhea",
      target: RhoVoiceSessionRequest.Target(serverID: "srv_1"),
      transport: "websocket", audio: RhoVoiceSessionRequest.AudioFormats()
    ))
    #expect(grant.sessionID == "vs_9")
    let request = try #require(requests.value.first)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer rba-test")
    #expect(request.url?.path() == "/v1/voice/session")
    let body = try #require(request.httpBody)
    let json = try JSONDecoder().decode(RealtimeJSON.self, from: body)
    #expect(json["engine"]?.stringValue == "rhobear-omni")
    #expect(json["voice"]?.stringValue == "rhea")
    #expect(json["target"]?["serverID"]?.stringValue == "srv_1")
  }

  @Test func requestsStayBoundToTheirOriginSnapshot() async throws {
    let first = RhoVoiceConfiguration(gateway: "https://one.example", token: "first-secret")!
    let second = RhoVoiceConfiguration(gateway: "https://two.example", token: "second-secret")!
    let requests = LockIsolated<[URLRequest]>([])
    let client = RhoVoiceClient.makeLive { request in
      requests.withValue { $0.append(request) }
      let data = Data(#"{"session":{"id":"vs_9"},"transport":{"type":"websocket","url":"wss://rt.example","token":"eph"}}"#.utf8)
      return (data, self.http(200, url: request.url!))
    }
    let request = RhoVoiceSessionRequest(
      engine: "rhobear-omni", brain: "conversation",
      transport: "websocket", audio: RhoVoiceSessionRequest.AudioFormats()
    )
    _ = try await client.createSession(first, request)
    _ = try await client.createSession(second, request)
    #expect(requests.value.map { $0.url?.host() } == ["one.example", "two.example"])
    #expect(requests.value.map { $0.value(forHTTPHeaderField: "Authorization") } == [
      "Bearer first-secret", "Bearer second-secret",
    ])
  }

  @Test func crossOriginResponsesAndInsecureTransportFailClosed() async {
    let configuration = RhoVoiceConfiguration(gateway: "https://one.example", token: "secret")!
    let client = RhoVoiceClient.makeLive { request in
      (Data(), self.http(200, url: URL(string: "https://two.example/v1/voice/session")!))
    }
    await #expect(throws: RhoVoiceError.invalidResponse) {
      try await client.createSession(configuration, RhoVoiceSessionRequest(
        engine: "rhobear-omni", brain: "conversation",
        transport: "websocket", audio: RhoVoiceSessionRequest.AudioFormats()
      ))
    }
    #expect(RhoVoiceConfiguration(gateway: "http://one.example", token: "secret") == nil)
  }

  @Test func catalogMergesRoutesAndToleratesAbsentOnes() async {
    let restore = preserveSettings(); defer { restore() }
    configure()
    // Both routes absent: an older gateway, still ready for sessions.
    var client = RhoVoiceClient.makeLive { request in
      (Data(), self.http(404, url: request.url!))
    }
    #expect(await client.catalog(RhoVoiceConfiguration.current()!) == .unsupported)

    // Models listed, voices absent: a partial catalog still lists.
    client = RhoVoiceClient.makeLive { request in
      if request.url?.path() == "/v1/voice/models" {
        return (Data(#"{"engines":[{"id":"rhobear-omni"}]}"#.utf8), self.http(200, url: request.url!))
      }
      return (Data(), self.http(404, url: request.url!))
    }
    let answer = await client.catalog(RhoVoiceConfiguration.current()!)
    #expect(answer.catalog?.engines?.first?.id == "rhobear-omni")
    #expect(answer.catalog?.voices == nil)

    // A refused account is unauthorized, never "offline".
    client = RhoVoiceClient.makeLive { request in
      (Data(), self.http(401, url: request.url!))
    }
    #expect(await client.catalog(RhoVoiceConfiguration.current()!) == .unauthorized)
  }

  @Test func usageDecodesTiers() async throws {
    let restore = preserveSettings(); defer { restore() }
    configure()
    let client = RhoVoiceClient.makeLive { request in
      (Data(#"{"tiers":[{"tier":"premium","minutes":12.5,"price_usd":3.4}]}"#.utf8), self.http(200, url: request.url!))
    }
    let usage = try await client.usage(RhoVoiceConfiguration.current()!)
    #expect(usage.tiers == [RhoVoiceUsage.TierUsage(tier: "premium", minutes: 12.5, priceUSD: 3.4)])
  }

  @Test func oldCallFailureCannotOverwriteNewAccountEntitlement() {
    let restore = preserveSettings(); defer { restore() }
    configure(gateway: "https://one.example", token: "one")
    let first = RhoVoiceConfiguration.current()!
    @Shared(.rhoVoiceEntitlement) var entitlement
    let old = entitlement
    defer { $entitlement.withLock { $0 = old } }
    $entitlement.withLock { $0 = .unknown }
    configure(gateway: "https://two.example", token: "two")
    RhoVoiceEntitlement.recordFailure(RhoVoiceError.limited(message: "Old account"), configuration: first)
    #expect(entitlement == .unknown)
  }

  // MARK: Session payload

  @Test func rhoWireOmitsAutomaticChoicesAndSendsExplicitOnes() throws {
    var config = RealtimeSessionConfig(engine: .rhobearOmni, instructions: "hi", tools: [])
    config.model = "explicit-rho-model"
    config.rhoVoiceID = "rhea"
    let explicitWire = try JSONDecoder().decode(
      RealtimeJSON.self,
      from: RealtimeCommand.sessionUpdate(config).encoded()
    )
    let explicit = try #require(explicitWire["session"])
    #expect(explicit["type"]?.stringValue == "realtime")
    #expect(explicit["model"]?.stringValue == "explicit-rho-model")
    #expect(explicit["audio"]?["output"]?["voice"]?.stringValue == "rhea")

    // Automatic choices stay absent on the actual command wire so the grant's
    // negotiated model and voice are not overwritten by placeholder values.
    config.model = RealtimeSessionConfig.rhoDefaultModel
    config.rhoVoiceID = nil
    let automaticWire = try JSONDecoder().decode(
      RealtimeJSON.self,
      from: RealtimeCommand.sessionUpdate(config).encoded()
    )
    let automatic = try #require(automaticWire["session"])
    #expect(automatic["model"] == nil)
    #expect(automatic["audio"]?["output"]?["voice"] == nil)
  }

  // MARK: Entitlement (the one ledger)

  @Test func entitlementMapsUsageAndRefusals() async {
    let restore = preserveSettings(); defer { restore() }
    configure()
    var client = RhoVoiceClient.makeLive { request in
      (Data(#"{"tiers":[{"tier":"standard","minutes":3}]}"#.utf8), self.http(200, url: request.url!))
    }
    #expect(await client.entitlement(RhoVoiceConfiguration.current()!) == .entitled(RhoVoiceUsage(tiers: [
      RhoVoiceUsage.TierUsage(tier: "standard", minutes: 3, priceUSD: nil),
    ])))

    // No usage route: an older gateway doesn't gate; the session POST decides.
    client = RhoVoiceClient.makeLive { request in (Data(), self.http(404, url: request.url!)) }
    #expect(await client.entitlement(RhoVoiceConfiguration.current()!) == .unknown)

    client = RhoVoiceClient.makeLive { request in (Data(), self.http(401, url: request.url!)) }
    #expect(await client.entitlement(RhoVoiceConfiguration.current()!) == .signInRequired)

    client = RhoVoiceClient.makeLive { request in
      (Data(#"{"message":"Top up to keep talking."}"#.utf8), self.http(429, url: request.url!))
    }
    #expect(await client.entitlement(RhoVoiceConfiguration.current()!) == .limited("Top up to keep talking."))

    // No answer says nothing: unknown, never a block.
    client = RhoVoiceClient.makeLive { _ in throw URLError(.notConnectedToInternet) }
    #expect(await client.entitlement(RhoVoiceConfiguration.current()!) == .unknown)
  }

  @Test func entitlementGatesAvailability() {
    #expect(RhoVoiceAvailability.resolve(
      gateway: "https://g.example", token: "t", answer: .listed(.empty),
      entitlement: .limited("Top up.")
    ) == .unavailable("Top up."))
    #expect(RhoVoiceAvailability.resolve(
      gateway: "https://g.example", token: "t", answer: .listed(.empty),
      entitlement: .signInRequired
    ).isReady == false)
    // Unknown entitlement never blocks a configured, catalog-answered account.
    #expect(RhoVoiceAvailability.resolve(
      gateway: "https://g.example", token: "t", answer: .listed(.empty),
      entitlement: .unknown
    ) == .ready)
  }

  @Test func refusedSessionsRecordTheLimit() {
    let restore = preserveSettings(); defer { restore() }
    @Shared(.rhoVoiceEntitlement) var entitlement
    let old = entitlement
    defer { $entitlement.withLock { $0 = old } }
    $entitlement.withLock { $0 = nil }
    RhoVoiceEntitlement.recordFailure(RhoVoiceError.limited(message: "Top up."))
    #expect(entitlement == .limited("Top up."))
    RhoVoiceEntitlement.recordFailure(RhoVoiceError.signInRequired)
    #expect(entitlement == .signInRequired)
    // Other failures say nothing of the account's standing.
    RhoVoiceEntitlement.recordFailure(RhoVoiceError.unsupportedTransport)
    #expect(entitlement == .signInRequired)
    RhoVoiceEntitlement.recordFailure(URLError(.timedOut))
    #expect(entitlement == .signInRequired)
  }
}
