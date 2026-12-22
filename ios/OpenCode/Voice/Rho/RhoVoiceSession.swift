import Foundation

/// RHOBEAR voice session negotiation wire models
/// (`docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md` §8):
///
/// ```text
/// POST /v1/voice/session
/// POST /v1/voice/session/{id}/resume
/// POST /v1/voice/session/{id}/end
/// GET  /v1/voice/models
/// GET  /v1/voice/voices
/// GET  /v1/voice/usage
/// ```
///
/// The phone sends what it wants (engine, brain, catalog model and voice,
/// attached coding target, transport capability, audio formats) and gets
/// short-lived connection credentials back. Provider credentials stay
/// server-side; the tokens returned here are ephemeral and never logged.

nonisolated struct RhoVoiceSessionRequest: Equatable, Sendable, Encodable {
  /// `rhobear-omni`, or another engine ID from the gateway's catalog.
  var engine: String
  /// `conversation` or `openrho-session` (the attached coding session is the brain).
  var brain: String
  /// The picked catalog model; nil lets the server choose for the tier.
  var model: String?
  /// The picked catalog voice ID; nil lets the server choose.
  var voice: String?
  /// The attached OpenRho server and coding session, when the call has one.
  var target: Target?
  /// `websocket`: the Realtime-compatible Omni adapter transport this build
  /// speaks. (Native WebRTC/LiveKit join when a native transport ships.)
  var transport: String
  var audio: AudioFormats

  nonisolated struct Target: Equatable, Sendable, Encodable {
    /// The attached server's stable identity (`VoiceDelegatorWorkspace.serverID`).
    var serverID: String
    /// The coding session delegations land in, when one is attached.
    var sessionID: String? = nil
  }

  nonisolated struct AudioFormats: Equatable, Sendable, Encodable {
    /// PCM16 mono at 24 kHz at the engine boundary, per the contract.
    var input = "pcm16-24k"
    var output = "pcm16-24k"
  }
}

/// The transport a session grant names. `websocket` is the Omni adapter's
/// Realtime-compatible socket; `liveKit` is the RHOBEAR voice gateway's
/// native answer (`{"url","token","room",…}`), decoded so the failure is
/// honest and explicit until a native LiveKit transport ships (follow-up).
nonisolated enum RhoVoiceTransport: Equatable, Sendable {
  case websocket(url: URL, token: String, expiresAt: Date?)
  case liveKit(url: URL, token: String, room: String?, expiresAt: Date?)
}

/// A negotiated voice session: its ID (for resume/end), expiry, and transport.
nonisolated struct RhoVoiceSessionGrant: Equatable, Sendable {
  var sessionID: String
  var transport: RhoVoiceTransport
}

nonisolated enum RhoVoiceSessionCodec {
  enum CodingKeys: String, CodingKey {
    case session, transport, id
    case url, token, room, type
    case expiresAt = "expires_at"
    case expiresIn = "expires_in"
  }

  /// Decodes both documented envelope (`{"session":{"id",…},"transport":{…}}`)
  /// and the current gateway's flat LiveKit answer (`{"url","token","room",…}`).
  static func decodeGrant(from data: Data, now: Date = Date()) throws -> RhoVoiceSessionGrant {
    guard let root = try? JSONDecoder().decode(RealtimeJSON.self, from: data),
          case let .object(fields) = root
    else { throw RhoVoiceError.invalidResponse }

    func string(_ key: String, in object: [String: RealtimeJSON]) -> String? {
      object[key]?.stringValue
    }

    /// Expiry fields arrive as a string on some gateways and a number on others.
    func number(_ key: String, in object: [String: RealtimeJSON]) -> Double? {
      switch object[key] {
      case let .string(text): Double(text)
      case let .number(value): value
      default: nil
      }
    }

    // Flat gateway answer (LiveKit): url + token at the top level.
    if let urlString = string("url", in: fields), let token = string("token", in: fields) {
      guard let url = URL(string: urlString) else { throw RhoVoiceError.invalidResponse }
      let expiry = number("expires_in", in: fields)
        .map { now.addingTimeInterval($0) }
      return RhoVoiceSessionGrant(
        sessionID: string("room", in: fields) ?? "",
        transport: .liveKit(url: url, token: token, room: string("room", in: fields), expiresAt: expiry)
      )
    }

    guard case let .object(session)? = fields["session"],
          let sessionID = string("id", in: session),
          case let .object(transport)? = fields["transport"]
    else { throw RhoVoiceError.invalidResponse }

    let expiry = number("expires_at", in: session)
      .map { Date(timeIntervalSince1970: $0) }
    switch string("type", in: transport) {
    case "websocket":
      guard let urlString = string("url", in: transport),
            let url = URL(string: urlString),
            let token = string("token", in: transport)
      else { throw RhoVoiceError.invalidResponse }
      return RhoVoiceSessionGrant(
        sessionID: sessionID,
        transport: .websocket(url: url, token: token, expiresAt: expiry)
      )
    case "livekit":
      guard let urlString = string("url", in: transport),
            let url = URL(string: urlString),
            let token = string("token", in: transport)
      else { throw RhoVoiceError.invalidResponse }
      return RhoVoiceSessionGrant(
        sessionID: sessionID,
        transport: .liveKit(url: url, token: token, room: string("room", in: transport), expiresAt: expiry)
      )
    default:
      throw RhoVoiceError.unsupportedTransport
    }
  }
}

nonisolated enum RhoVoiceError: Error, Equatable, LocalizedError, Sendable {
  /// No gateway URL or no account token: the engine is not set up.
  case notConfigured
  /// The gateway refused the account (401/403).
  case signInRequired
  /// The account can't start this call (402/429): the server's own message
  /// carries the renewal, upgrade, or top-up path.
  case limited(message: String)
  case rejected(status: Int, message: String)
  case invalidResponse
  /// The grant named a transport this build can't use (native LiveKit).
  case unsupportedTransport
  /// The gateway has no voice routes at all.
  case unsupported

  var errorDescription: String? {
    switch self {
    case .notConfigured:
      "Set up RHOBEAR Omni in Settings › Voice to call with Rho."
    case .signInRequired:
      "Sign in to your RHOBEAR account again in Settings › Voice."
    case let .limited(message):
      message
    case let .rejected(_, message):
      message
    case .invalidResponse:
      "Couldn’t start voice: The RHOBEAR voice server returned an invalid response."
    case .unsupportedTransport:
      "This RHOBEAR voice server offered a transport this build doesn’t support yet."
    case .unsupported:
      "This server doesn’t offer RHOBEAR voice."
    }
  }

  static func fromHTTPResponse(statusCode: Int, data: Data) -> Self {
    if statusCode == 404 { return .unsupported }
    if statusCode == 401 || statusCode == 403 { return .signInRequired }
    let message = ServerVoiceError.extractServerMessage(from: data)
      ?? "Couldn’t start voice (HTTP \(statusCode))."
    if statusCode == 402 || statusCode == 429 { return .limited(message: message) }
    return .rejected(status: statusCode, message: message)
  }
}

/// `GET /v1/voice/usage`: the account's voice consumption from the one
/// RHOBEAR ledger (`rhobear-voice` gateway shape: minutes per tier + price).
nonisolated struct RhoVoiceUsage: Equatable, Sendable {
  struct TierUsage: Equatable, Sendable {
    var tier: String
    var minutes: Double
    var priceUSD: Double?
  }
  var tiers: [TierUsage]
}
