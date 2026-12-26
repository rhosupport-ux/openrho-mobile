// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
import Dependencies
import Foundation
import Sharing

/// One voice `GET /v1/voice/voices` lists; `credit` names whose voice it is,
/// where its licence asks for that.
nonisolated struct RhoVoice: Equatable, Sendable, Identifiable, Decodable {
  var id: String
  var title: String?
  var credit: String?

  var name: String { title ?? id }
}

/// What RHOBEAR last offered this account; nil while Omni isn't open to it, or
/// hasn't answered since the app started: then no screen names it.
nonisolated struct RhoVoiceOffer: Equatable, Sendable {
  var voices: [RhoVoice]

  /// The saved voice, unless a list that answered no longer has it.
  func voice(_ saved: String) -> RhoVoice? { voices.first { $0.id == saved } }
}

extension SharedKey where Self == InMemoryKey<RhoVoiceOffer?>.Default {
  nonisolated static var rhoVoiceOffer: Self {
    Self[.inMemory("rho-voice-offer"), default: nil]
  }
}

extension SharedKey where Self == AppStorageKey<String>.Default {
  /// The picked voice's ID, empty for Rho's own.
  nonisolated static var rhoVoice: Self {
    Self[.appStorage("rho-voice-voice"), default: ""]
  }
}

/// The way into one call. `token` opens the room for a minute after it was
/// made: never kept, never in a log.
nonisolated struct RhoVoiceSession: Equatable, Sendable, CustomStringConvertible {
  var id: String
  var url: String
  var token: String

  var description: String { "RhoVoiceSession(\(id))" }

  /// `{session: {id}, transport: {type: "livekit", url, token}}`.
  init?(_ data: Data) {
    guard let root = try? JSONDecoder().decode(RealtimeJSON.self, from: data),
          let transport = root["transport"], transport["type"]?.stringValue == "livekit",
          let id = root["session"]?["id"]?.stringValue,
          let url = transport["url"]?.stringValue, let token = transport["token"]?.stringValue
    else { return nil }
    self.init(id: id, url: url, token: token)
  }

  init(id: String, url: String, token: String) {
    self.id = id
    self.url = url
    self.token = token
  }
}

/// Why an Omni call didn't open.
nonisolated enum RhoVoiceError: Error, Equatable, LocalizedError, Sendable {
  case signIn
  case notOpen
  case invalidResponse
  /// RHOBEAR's own finished sentence: no credit left, many people talking, an app too old.
  case rejected(status: Int, message: String)

  /// The call this phone wants back into has ended.
  var isOver: Bool {
    if case let .rejected(status, _) = self { return status == 410 || status == 404 }
    return false
  }

  var errorDescription: String? {
    switch self {
    case .signIn: "Sign in with RHOBEAR to talk with Omni."
    case .notOpen: "RHOBEAR Omni isn’t open yet."
    case .invalidResponse: "Couldn’t start voice: The server returned an invalid response."
    case let .rejected(_, message): message
    }
  }
}

/// Omni at `api.rhobear.ai`, with the RHOBEAR account this phone is signed in
/// with: a paired computer has no part in it.
nonisolated struct RhoVoiceClient: Sendable {
  /// Nil while Omni isn't open to this account, or nobody is signed in.
  /// Throws when RHOBEAR doesn't answer.
  var offer: @Sendable () async throws -> RhoVoiceOffer?
  /// Throws `RhoVoiceError`.
  var createSession: @Sendable (_ voice: String?) async throws -> RhoVoiceSession
  /// A new way into the same call. Throws `RhoVoiceError`.
  var resumeSession: @Sendable (_ id: String) async throws -> RhoVoiceSession
  /// Ends the call; a failure is logged, never thrown: RHOBEAR ends it by itself.
  var endSession: @Sendable (_ id: String) async -> Void

  /// Asks again and keeps the answer for every screen; no answer changes nothing.
  func refresh() async {
    guard let offer = try? await offer() else { return }
    @Shared(.rhoVoiceOffer) var known
    if known != offer { $known.withLock { $0 = offer } }
  }
}

nonisolated enum RhoVoiceOfferCancelID { case ask }

nonisolated extension RhoVoiceClient: DependencyKey {
  static let engine = "rhobear-omni"
  private static let base = "https://api.rhobear.ai/v1/voice/"

  static let liveValue = make(
    token: {
      @Shared(.rhobearAccount) var account
      return account?.token
    },
    send: { try await session.data(for: $0) }
  )

  /// A redirect would carry the account's token to another address.
  private static let session = URLSession(configuration: .ephemeral, delegate: RhoVoiceNoRedirects(), delegateQueue: nil)

  static func make(
    token: @escaping @Sendable () async -> String?,
    send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)
  ) -> Self {
    /// Nil when nobody is signed in.
    @Sendable func ask(_ path: String, method: String = "GET", body: RealtimeJSON? = nil, seconds: TimeInterval = 10) async throws -> (data: Data, status: Int)? {
      guard let token = await token() else { return nil }
      var request = URLRequest(url: URL(string: base + path)!, timeoutInterval: seconds)
      request.httpMethod = method
      request.setValue("application/json", forHTTPHeaderField: "Accept")
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      if let body {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
      }
      let (data, response) = try await send(request)
      return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    @Sendable func open(_ path: String, body: RealtimeJSON? = nil) async throws -> RhoVoiceSession {
      let answer: (data: Data, status: Int)?
      do {
        answer = try await ask(path, method: "POST", body: body, seconds: 15)
      } catch is URLError {
        try Task.checkCancellation()
        throw RhoVoiceError.rejected(status: 0, message: VoiceCallUserMessage.networkStartFallback)
      }
      guard let answer else { throw RhoVoiceError.signIn }
      guard (200..<300).contains(answer.status) else {
        AppLog.voice.notice("Omni call HTTP \(answer.status)")
        if answer.status == 401 { throw RhoVoiceError.signIn }
        // Without the route at all, the answer names no reason of its own.
        if answer.status == 404, path == "session" { throw RhoVoiceError.notOpen }
        throw RhoVoiceError.rejected(
          status: answer.status,
          message: ServerVoiceError.extractServerMessage(from: answer.data) ?? "Couldn’t start voice (HTTP \(answer.status))."
        )
      }
      guard let session = RhoVoiceSession(answer.data) else { throw RhoVoiceError.invalidResponse }
      return session
    }

    return Self(
      offer: {
        guard let models = try await ask("models"), models.status == 200,
              try JSONDecoder().decode(RhoVoiceModelsBody.self, from: models.data).engines.contains(where: { $0.id == engine })
        else { return nil }
        // Without the voices Omni still talks, with Rho's own.
        guard let voices = try await ask("voices"), voices.status == 200,
              let listed = try? JSONDecoder().decode(RhoVoicesBody.self, from: voices.data)
        else { return RhoVoiceOffer(voices: []) }
        return RhoVoiceOffer(voices: listed.voices)
      },
      createSession: { voice in
        var request: [String: RealtimeJSON] = [
          "engine": .string(engine), "transport": .string("livekit"), "tools": .array(RhoOmniChats.methods.map { .string($0) }),
        ]
        request["voice"] = voice.map { .string($0) }
        return try await open("session", body: .object(request))
      },
      resumeSession: { try await open("session/\($0)/resume") },
      endSession: { id in
        do {
          _ = try await ask("session/\(id)/end", method: "POST", seconds: 5)
        } catch {
          AppLog.voice.notice("Ending an Omni call failed; RHOBEAR ends it by itself")
        }
      }
    )
  }

  static let testValue = Self(
    offer: { nil },
    createSession: { _ in throw RhoVoiceError.invalidResponse },
    resumeSession: { _ in throw RhoVoiceError.invalidResponse },
    endSession: { _ in }
  )
}

nonisolated private struct RhoVoiceModelsBody: Decodable {
  var engines: [RhoVoiceEngineBody]
}

nonisolated private struct RhoVoiceEngineBody: Decodable {
  var id: String
}

nonisolated private struct RhoVoicesBody: Decodable {
  var voices: [RhoVoice]
}

nonisolated private final class RhoVoiceNoRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

nonisolated extension DependencyValues {
  var rhoVoice: RhoVoiceClient {
    get { self[RhoVoiceClient.self] }
    set { self[RhoVoiceClient.self] = newValue }
  }
}
