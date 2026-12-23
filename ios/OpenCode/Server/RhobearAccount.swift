import Dependencies
import Foundation

/// The RHOBEAR account this phone is signed in with, for "Your servers".
/// `token` is a RHOBEAR session: never log it. Kept in the keychain like a
/// server's password (`SharedKey.rhobearAccount`).
nonisolated struct RhobearAccount: Equatable, Codable, Sendable {
  var token: String
  var email: String?
  var signedInWith: String?
}

/// One of the account's computers, as `GET /v1/machines` lists it.
nonisolated struct RhobearMachine: Equatable, Codable, Sendable, Identifiable {
  var id: String
  var name: String
  var os: String?
  var online: Bool?

  var isOnline: Bool { online == true }
}

/// The account's plan (`GET /v1/plans/status`). `channel` says who bills it: web, apple or google.
nonisolated struct RhobearPlan: Equatable, Codable, Sendable {
  var active: Bool
  var plan: String?
  var label: String?
  var channel: String?
  var credits: Credits?

  nonisolated struct Credits: Equatable, Codable, Sendable {
    var granted: Double
    var left: Double
    var periodEnd: String?
    var renews: Bool
  }

  static let none = Self(active: false)
}

/// A refused or failed account call: `code` is the cloud's `error` (or
/// `network`), `status` its HTTP status (0 offline).
nonisolated struct RhobearAccountError: Error, Equatable, Sendable {
  var code: String
  var status: Int

  /// The session no longer signs anything in (signed out from another device, or expired).
  var isSignedOut: Bool { status == 401 }

  static let malformed = Self(code: "malformed_answer", status: 200)
}

/// Sign-in and "Your servers" against RHOBEAR's cloud: `start` a sign-in and
/// open its address in the browser, catch `openrho://auth/done` (`callback`),
/// `finish` it with the start's secret (only the phone that started it holds
/// that), then list `machines`. A signed-in `server` is the relay's address
/// for that machine with the session as its `Authorization`, so the rest of
/// the app talks to it exactly as to a paired server. The same contract as
/// Android's `RhobearAccount.kt`.
nonisolated struct RhobearAccountClient: Sendable {
  var baseURL = URL(string: "https://api.rhobear.ai")!
  var send: @Sendable (URLRequest) async throws -> (Data, URLResponse)

  struct Started: Equatable, Sendable {
    var handoff: String
    var secret: String
    /// Nil when the cloud emailed the link instead.
    var url: URL?
  }

  enum Callback: Equatable, Sendable {
    case done(handoff: String, code: String)
    /// `handoff` says which sign-in failed; only the phone that started that one acts on it.
    case failed(reason: String, handoff: String?)
  }

  /// `GET /v1/auth/rhobear/options`: the ways in the cloud offers right now.
  func options() async throws(RhobearAccountError) -> [String] {
    struct Options: Decodable { var enabled: Bool?; var methods: [String]? }
    let options: Options = try await call("GET", ["v1", "auth", "rhobear", "options"])
    return options.enabled == true ? options.methods ?? [] : []
  }

  /// `POST /v1/auth/rhobear/start`: `method` is apple, google, github or email (then `email` gets the link).
  func start(_ method: String, email: String?) async throws(RhobearAccountError) -> Started {
    struct Answer: Decodable { var handoff: String; var secret: String; var url: String? }
    var body: [String: any Sendable] = ["method": method, "returnTo": "openrho"]
    if let email { body["email"] = email }
    let answer: Answer = try await call("POST", ["v1", "auth", "rhobear", "start"], body: body)
    return Started(handoff: answer.handoff, secret: answer.secret, url: answer.url.flatMap(URL.init(string:)))
  }

  /// `POST /v1/auth/rhobear/finish`: the code the link brought back, proven with the start's secret.
  func finish(handoff: String, code: String, secret: String) async throws(RhobearAccountError) -> RhobearAccount {
    struct Answer: Decodable { var accessToken: String; var email: String?; var signedInWith: String? }
    let answer: Answer = try await call(
      "POST", ["v1", "auth", "rhobear", "finish"], body: ["handoff": handoff, "code": code, "secret": secret]
    )
    return RhobearAccount(token: answer.accessToken, email: answer.email, signedInWith: answer.signedInWith)
  }

  /// `GET /v1/machines`: the account's computers, with whether each is dialled in right now.
  func machines(_ account: RhobearAccount) async throws(RhobearAccountError) -> [RhobearMachine] {
    struct Answer: Decodable { var machines: [RhobearMachine] }
    let answer: Answer = try await call("GET", ["v1", "machines"], account: account)
    return answer.machines
  }

  /// Ends this phone's session only (`DELETE /v1/auth/devices/<current>`); the account's other sign-ins stay.
  func signOut(_ account: RhobearAccount) async throws(RhobearAccountError) {
    struct Device: Decodable { var id: String; var current: Bool? }
    struct Answer: Decodable { var devices: [Device]? }
    let answer: Answer = try await call("GET", ["v1", "auth", "devices"], account: account)
    guard let current = answer.devices?.first(where: { $0.current == true }) else { return }
    let _: Ignored = try await call("DELETE", ["v1", "auth", "devices", current.id], account: account)
  }

  /// Deletes the whole account (`DELETE /v1/account`), its person having said
  /// they want no copy of their data. False when the cloud took the request
  /// but is still stopping billing or a server first, so nothing is erased yet.
  func delete(_ account: RhobearAccount) async throws(RhobearAccountError) -> Bool {
    struct Answer: Decodable { var erased: Bool? }
    let answer: Answer = try await call("DELETE", ["v1", "account"], account: account, body: ["exportOptedOut": true])
    return answer.erased == true
  }

  /// `GET /v1/plans/status`: the account's plan and what is left of it, whoever bills it.
  func plan(_ account: RhobearAccount) async throws(RhobearAccountError) -> RhobearPlan {
    try await call("GET", ["v1", "plans", "status"], account: account)
  }

  /// `POST /v1/plans/store/prepare`, before the App Store's sheet opens: refused (`pack_active`) while the account
  /// has a plan anywhere. Returns the token that ties the purchase to this account.
  func preparePlanPurchase(_ account: RhobearAccount) async throws(RhobearAccountError) -> UUID {
    struct Answer: Decodable { var accountToken: UUID }
    let answer: Answer = try await call("POST", ["v1", "plans", "store", "prepare"], account: account, body: ["store": "apple"])
    return answer.accountToken
  }

  /// `POST /v1/plans/store/verify`: hands in a paid purchase. The cloud asks Apple itself; the plan is open when this returns.
  func verifyPlanPurchase(_ account: RhobearAccount, transactionID: String) async throws(RhobearAccountError) {
    let _: Ignored = try await call(
      "POST", ["v1", "plans", "store", "verify"], account: account, body: ["store": "apple", "transactionId": transactionID]
    )
  }

  /// `POST /v1/safety/reports`, the public report channel: its reference. No account goes with it.
  func report(_ report: ReplyReport) async throws(RhobearAccountError) -> String {
    struct Answer: Decodable { var reference: String }
    let answer: Answer = try await call("POST", ["v1", "safety", "reports"], body: [
      "category": report.reason.category, "target": "OpenRho for iPhone: an AI reply",
      "description": report.description, "good_faith": true, "accurate": true,
    ])
    return answer.reference
  }

  /// The paired-server form of `machine`: the relay's address for it, authorized by the session.
  func server(_ machine: RhobearMachine, _ account: RhobearAccount) -> OpenCodeServer {
    OpenCodeServer(
      url: address(["v1", "machines", machine.id, "c"]).absoluteString,
      // The form's default, so a saved entry keeps its `persistenceID`.
      username: "opencode",
      password: "",
      name: machine.name,
      headers: [.init(name: "Authorization", value: "Bearer \(account.token)")]
    )
  }

  /// Whether `server` came from "Your servers" (a session, not a password), so signing out removes it.
  static func isSignedIn(_ server: OpenCodeServer) -> Bool {
    server.password.isEmpty && !server.relayPath.isEmpty
      && server.headers.contains { $0.name.caseInsensitiveCompare("Authorization") == .orderedSame && $0.value.hasPrefix("Bearer ") }
  }

  /// The browser's way back: `openrho://auth/done?handoff=…&code=…`, or
  /// `…&error=<reason>`. Nil for any other link.
  static func callback(_ url: URL) -> Callback? {
    guard url.scheme?.lowercased() == "openrho", url.host()?.lowercased() == "auth", url.path() == "/done",
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return nil }
    func value(_ name: String) -> String? {
      components.queryItems?.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
    }
    let handoff = value("handoff")
    if let reason = value("error") { return .failed(reason: reason, handoff: handoff) }
    guard let handoff, let code = value("code") else { return .failed(reason: "not_finished", handoff: handoff) }
    return .done(handoff: handoff, code: code)
  }

  private struct Ignored: Decodable { init(from _: any Decoder) throws {} }

  /// Each segment is encoded whole, so an id can never add or climb a level.
  private func address(_ segments: [String]) -> URL {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove("/")
    let path = segments.map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }.joined(separator: "/")
    var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
    components.percentEncodedPath = "/" + path
    return components.url!
  }

  private struct Refusal: Decodable { var error: String? }

  private func call<Answer: Decodable>(
    _ method: String, _ segments: [String], account: RhobearAccount? = nil, body: [String: any Sendable]? = nil
  ) async throws(RhobearAccountError) -> Answer {
    var request = URLRequest(url: address(segments), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    request.httpMethod = method
    if let account { request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization") }
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try? JSONSerialization.data(withJSONObject: body)
    }
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await send(request)
    } catch {
      throw RhobearAccountError(code: "network", status: 0)
    }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(status) else {
      let refusal = try? JSONDecoder().decode(Refusal.self, from: data)
      throw RhobearAccountError(code: refusal?.error ?? "http_\(status)", status: status)
    }
    guard let answer = try? JSONDecoder().decode(Answer.self, from: data.isEmpty ? Data("{}".utf8) : data) else {
      throw .malformed
    }
    return answer
  }
}

nonisolated extension RhobearAccountClient: DependencyKey {
  /// A redirect is never followed: it would carry the session to wherever it points.
  private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
      newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) { completionHandler(nil) }
  }

  static let liveValue: Self = {
    let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    return Self { try await session.data(for: $0) }
  }()

  /// Offline unless a test answers.
  static let testValue = Self { _ in throw URLError(.notConnectedToInternet) }
}

nonisolated extension DependencyValues {
  var rhobearAccount: RhobearAccountClient {
    get { self[RhobearAccountClient.self] }
    set { self[RhobearAccountClient.self] = newValue }
  }
}
