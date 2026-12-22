import Dependencies
import Foundation
import Sharing

/// The RHOBEAR voice gateway client (`docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md` §8).
///
/// The gateway address and the account token are one persisted credential
/// (`SharedKey.rhoVoiceCredential`), captured by each caller so one request or
/// call never crosses origins mid-flight. Provider credentials never
/// touch the phone: session grants carry short-lived tokens, which are never
/// logged. Routes the gateway doesn't have yet (catalog, resume, end, usage on
/// an older gateway) answer 404 and decode as honest "unsupported" states.
nonisolated struct RhoVoiceClient: Sendable {
  /// The gateway's engine/model/voice catalog (merged `models` + `voices`).
  var catalog: @Sendable (_ configuration: RhoVoiceConfiguration) async -> RhoVoiceCatalogAnswer
  /// Negotiates a new voice session: `POST /v1/voice/session`.
  var createSession: @Sendable (_ configuration: RhoVoiceConfiguration, _ request: RhoVoiceSessionRequest) async throws -> RhoVoiceSessionGrant
  /// Re-attaches to an existing session: `POST /v1/voice/session/{id}/resume`.
  var resumeSession: @Sendable (_ configuration: RhoVoiceConfiguration, _ sessionID: String) async throws -> RhoVoiceSessionGrant
  /// Hangup: `POST /v1/voice/session/{id}/end`. Success and an already-absent
  /// route/session (404) return true; transport and other HTTP failures return
  /// false so the caller can retry without inheriting call cancellation.
  var endSession: @Sendable (_ configuration: RhoVoiceConfiguration, _ sessionID: String) async -> Bool
  /// The account's voice usage from the one RHOBEAR ledger: `GET /v1/voice/usage`.
  var usage: @Sendable (_ configuration: RhoVoiceConfiguration) async throws -> RhoVoiceUsage
  /// Whether the account may start a call, mapped from the usage route and
  /// its errors. A gateway without the route answers `.unknown`, never a block.
  var entitlement: @Sendable (_ configuration: RhoVoiceConfiguration) async -> RhoVoiceEntitlement
}

nonisolated extension RhoVoiceClient: DependencyKey {
  private enum Route {
    static let session = "/v1/voice/session"
    static let models = "/v1/voice/models"
    static let voices = "/v1/voice/voices"
    static let usage = "/v1/voice/usage"
    static func resume(_ sessionID: String) -> String { "\(session)/\(sessionID)/resume" }
    static func end(_ sessionID: String) -> String { "\(session)/\(sessionID)/end" }
  }

  /// One account-bearing gateway request bound to its immutable configuration.
  private static func makeRequest(
    path: String,
    configuration: RhoVoiceConfiguration,
    method: String = "GET",
    timeout: TimeInterval = 10,
    body: Data? = nil
  ) -> URLRequest {
    var request = URLRequest(url: configuration.baseURL.appending(path: path))
    request.httpMethod = method
    request.timeoutInterval = timeout
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = body
    }
    return request
  }

  /// One GET that may simply not exist on an older gateway: nil on 404.
  private static func fetchIfOffered(
    path: String,
    configuration: RhoVoiceConfiguration,
    send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
  ) async -> RhoVoiceRouteAnswer {
    let request = makeRequest(path: path, configuration: configuration, timeout: 5)
    do {
      let (data, response) = try await send(request)
      guard let http = response as? HTTPURLResponse, configuration.owns(http.url) else { return .noAnswer }
      if http.statusCode == 404 { return .unsupported }
      if http.statusCode == 401 || http.statusCode == 403 { return .unauthorized }
      guard (200..<300).contains(http.statusCode) else { return .noAnswer }
      return .answered(data)
    } catch {
      return .noAnswer
    }
  }

  static let liveValue = makeLive()

  /// Redirects are refused before URLSession can replay an Authorization
  /// header. The response-origin check below is a second, transport-independent fence.
  private static let accountSession: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.waitsForConnectivity = false
    return URLSession(configuration: configuration, delegate: RhoVoiceRedirectDelegate(), delegateQueue: nil)
  }()

  /// The live client with its transport injectable, so tests can answer as
  /// the gateway would (and an older gateway's 404s stay honest states).
  static func makeLive(
    send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
      try await accountSession.data(for: $0)
    }
  ) -> Self {
    @Sendable func perform(_ urlRequest: URLRequest, configuration: RhoVoiceConfiguration) async throws -> (Data, HTTPURLResponse) {
      let data: Data
      let response: URLResponse
      do {
        (data, response) = try await send(urlRequest)
      } catch {
        AppLog.voice.error("Rho voice request failed: \(OpenCodeClient.logDescription(error))")
        throw RhoVoiceError.rejected(
          status: 0,
          message: error is URLError ? "No connection." : "Couldn’t reach the RHOBEAR voice server."
        )
      }
      guard let http = response as? HTTPURLResponse, configuration.owns(http.url) else {
        throw RhoVoiceError.invalidResponse
      }
      return (data, http)
    }
    return Self(
      catalog: { configuration in
        async let modelsAnswer = fetchIfOffered(path: Route.models, configuration: configuration, send: send)
        async let voicesAnswer = fetchIfOffered(path: Route.voices, configuration: configuration, send: send)
        let models = await modelsAnswer
        let voices = await voicesAnswer
        if models == .unauthorized || voices == .unauthorized { return .unauthorized }
        // Any unreadable/failed half invalidates the combined answer. A valid
        // empty array remains distinct from malformed content.
        if case .noAnswer = models { return .noAnswer }
        if case .noAnswer = voices { return .noAnswer }
        if models == .unsupported, voices == .unsupported { return .unsupported }
        var catalog = RhoVoiceCatalog.empty
        if case let .answered(data) = models {
          guard let engines = RhoVoiceCatalogCodec.decodeModels(from: data) else { return .noAnswer }
          catalog.engines = engines
        }
        if case let .answered(data) = voices {
          guard let voices = RhoVoiceCatalogCodec.decodeVoices(from: data) else { return .noAnswer }
          catalog.voices = voices
        }
        return .listed(catalog)
      },
      createSession: { configuration, request in
        let body = try JSONEncoder().encode(request)
        let urlRequest = makeRequest(
          path: Route.session, configuration: configuration, method: "POST", timeout: 15, body: body
        )
        let (data, http) = try await perform(urlRequest, configuration: configuration)
        guard (200..<300).contains(http.statusCode) else {
          AppLog.voice.notice("Rho voice session HTTP \(http.statusCode)")
          throw RhoVoiceError.fromHTTPResponse(statusCode: http.statusCode, data: data)
        }
        return try RhoVoiceSessionCodec.decodeGrant(from: data)
      },
      resumeSession: { configuration, sessionID in
        let urlRequest = makeRequest(
          path: Route.resume(sessionID), configuration: configuration, method: "POST", timeout: 15
        )
        let (data, http) = try await perform(urlRequest, configuration: configuration)
        guard (200..<300).contains(http.statusCode) else {
          throw RhoVoiceError.fromHTTPResponse(statusCode: http.statusCode, data: data)
        }
        return try RhoVoiceSessionCodec.decodeGrant(from: data)
      },
      endSession: { configuration, sessionID in
        let urlRequest = makeRequest(
          path: Route.end(sessionID), configuration: configuration, method: "POST", timeout: 5
        )
        do {
          let (_, http) = try await perform(urlRequest, configuration: configuration)
          guard !(200..<300).contains(http.statusCode), http.statusCode != 404 else { return true }
          AppLog.network.error("Rho voice end-session HTTP \(http.statusCode)")
          return false
        } catch {
          AppLog.network.error("Rho voice end-session failed: \(OpenCodeClient.logDescription(error))")
          return false
        }
      },
      usage: { configuration in
        let urlRequest = makeRequest(path: Route.usage, configuration: configuration, timeout: 10)
        let (data, http) = try await perform(urlRequest, configuration: configuration)
        guard (200..<300).contains(http.statusCode) else {
          throw RhoVoiceError.fromHTTPResponse(statusCode: http.statusCode, data: data)
        }
        guard let usage = RhoVoiceCatalogCodec.decodeUsage(from: data) else { throw RhoVoiceError.invalidResponse }
        return usage
      },
      entitlement: { configuration in
        await Self.usageEntitlement(configuration: configuration, send: send)
      }
    )
  }

  /// `entitlement`'s implementation: usage maps to entitled, a missing route
  /// to unknown, and refusals to their honest states.
  private static func usageEntitlement(
    configuration: RhoVoiceConfiguration,
    send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
  ) async -> RhoVoiceEntitlement {
    let urlRequest = makeRequest(path: Route.usage, configuration: configuration, timeout: 10)
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await send(urlRequest)
    } catch {
      return .unknown
    }
    guard let http = response as? HTTPURLResponse, configuration.owns(http.url) else { return .unknown }
    if http.statusCode == 404 { return .unknown }
    if http.statusCode == 401 || http.statusCode == 403 { return .signInRequired }
    if http.statusCode == 402 || http.statusCode == 429 {
      let message = ServerVoiceError.extractServerMessage(from: data)
        ?? "Your RHOBEAR account can’t start voice calls right now."
      return .limited(message)
    }
    guard (200..<300).contains(http.statusCode), let usage = RhoVoiceCatalogCodec.decodeUsage(from: data) else {
      return .unknown
    }
    return .entitled(usage)
  }

  static let testValue = Self(
    catalog: { _ in .noAnswer },
    createSession: { _, _ in throw RhoVoiceError.notConfigured },
    resumeSession: { _, _ in throw RhoVoiceError.notConfigured },
    endSession: { _, _ in true },
    usage: { _ in throw RhoVoiceError.notConfigured },
    entitlement: { _ in .unknown }
  )
}

nonisolated private final class RhoVoiceRedirectDelegate: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

/// One catalog route's answer, before it merges into `RhoVoiceCatalogAnswer`.
private nonisolated enum RhoVoiceRouteAnswer: Equatable {
  case answered(Data)
  case unsupported
  case unauthorized
  case noAnswer
}

/// Tolerant decoding for the gateway's catalog and usage routes: documented
/// envelopes first, bare arrays and flat shapes after, so an older or simpler
/// gateway still lists what it has.
nonisolated enum RhoVoiceCatalogCodec {
  private struct ModelsEnvelope: Decodable {
    var engines: [RhoVoiceEngineInfo]?
    var models: [RhoVoiceModelInfo]?
  }

  /// `{"engines":[…]}`, a flat `{"models":[…]}` (one implicit engine), or a
  /// bare array of either. Unknown entries drop out; a readable route never
  /// fails the whole catalog.
  static func decodeModels(from data: Data) -> [RhoVoiceEngineInfo]? {
    let decoder = JSONDecoder()
    if let envelope = try? decoder.decode(ModelsEnvelope.self, from: data) {
      if let engines = envelope.engines { return engines }
      if let models = envelope.models {
        return [RhoVoiceEngineInfo(id: "rhobear-omni", title: nil, models: models)]
      }
    }
    // A bare `id` is a model unless at least one entry explicitly carries an
    // engine's `models` child. Decoding engines first would misclassify every
    // bare model because both wire types otherwise require only `id`.
    if let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
      if entries.contains(where: { $0["models"] != nil }) {
        // An engine-shaped array is authoritative even when one child is
        // malformed. Never reinterpret its entries as bare models.
        return try? decoder.decode([RhoVoiceEngineInfo].self, from: data)
      }
      if let models = try? decoder.decode([RhoVoiceModelInfo].self, from: data) {
        return [RhoVoiceEngineInfo(id: "rhobear-omni", title: nil, models: models)]
      }
    }
    return nil
  }

  private struct VoicesEnvelope: Decodable {
    var voices: [RhoVoiceOption]?
  }

  static func decodeVoices(from data: Data) -> [RhoVoiceOption]? {
    let decoder = JSONDecoder()
    if let voices = try? decoder.decode(VoicesEnvelope.self, from: data).voices { return voices }
    return try? decoder.decode([RhoVoiceOption].self, from: data)
  }

  private struct UsageEnvelope: Decodable {
    var tiers: [Tier]?
    struct Tier: Decodable {
      var tier: String?
      var minutes: Double?
      var price_usd: Double?
      var priceUSD: Double?
    }
  }

  static func decodeUsage(from data: Data) -> RhoVoiceUsage? {
    guard let envelope = try? JSONDecoder().decode(UsageEnvelope.self, from: data),
          let tiers = envelope.tiers,
          tiers.allSatisfy({ $0.minutes != nil })
    else { return nil }
    return RhoVoiceUsage(tiers: tiers.map {
      RhoVoiceUsage.TierUsage(tier: $0.tier ?? "standard", minutes: $0.minutes!, priceUSD: $0.priceUSD ?? $0.price_usd)
    })
  }
}

nonisolated extension DependencyValues {
  var rhoVoice: RhoVoiceClient {
    get { self[RhoVoiceClient.self] }
    set { self[RhoVoiceClient.self] = newValue }
  }
}
