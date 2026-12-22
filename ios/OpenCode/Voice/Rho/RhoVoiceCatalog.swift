import Foundation
import Sharing

/// RHOBEAR Omni voice: configuration and the server-driven catalog.
///
/// Nothing here is hard-coded to a model, provider URL, key name, or voice:
/// the gateway address and RHOBEAR account are visible settings, and engines,
/// models and voices come from the configured gateway's catalog
/// (`docs/OPENRHO-NATIVE-VOICE-OMNI-ENGINEERING.md` §8). Until a gateway is
/// configured and answers, the engine reports itself unavailable — never a
/// fake connected state.

/// One durable, atomic origin + credential snapshot. The gateway is stored in
/// the same keychain record as its token so neither a failed write nor a
/// concurrent reader can assemble a cross-origin pair.
nonisolated struct RhoVoiceCredential: Codable, Equatable, Sendable {
  var gateway: String
  var token: String?

  static let empty = Self(gateway: "", token: nil)
}

extension SharedKey where Self == KeychainKey<RhoVoiceCredential>.Default {
  // Read off the main actor too, by RhoVoiceConfiguration.current().
  nonisolated static var rhoVoiceCredential: Self {
    Self[.keychain("rhobear-voice-credential"), default: .empty]
  }
}

extension SharedKey where Self == AppStorageKey<String>.Default {
  /// The picked catalog model ID, empty for the server's default.
  nonisolated static var rhoVoiceModel: Self {
    Self[.appStorage("rho-voice-model"), default: ""]
  }

  /// The picked catalog voice ID, empty for the server's default.
  nonisolated static var rhoVoice: Self {
    Self[.appStorage("rho-voice-voice"), default: ""]
  }
}

extension SharedKey where Self == InMemoryKey<RhoVoiceCatalogAnswer?>.Default {
  /// The configured gateway's last catalog answer this run.
  nonisolated static var rhoVoiceCatalogAnswer: Self {
    Self[.inMemory("rho-voice-catalog"), default: nil]
  }
}

extension SharedKey where Self == InMemoryKey<RhoVoiceUsage?>.Default {
  nonisolated static var rhoVoiceUsage: Self {
    Self[.inMemory("rho-voice-usage"), default: nil]
  }
}

extension SharedKey where Self == InMemoryKey<Int>.Default {
  /// One launch/foreground/Settings/call-refusal epoch for the whole app.
  nonisolated static var rhoVoiceReadinessEpoch: Self {
    Self[.inMemory("rho-voice-readiness-epoch"), default: 0]
  }
}

extension SharedKey where Self == InMemoryKey<RhoVoiceEntitlement?>.Default {
  /// The account's last known voice entitlement this run: refreshed by
  /// Settings' probe, and recorded when a call's start is refused for
  /// sign-in or limits so routing stops offering what can't start.
  nonisolated static var rhoVoiceEntitlement: Self {
    Self[.inMemory("rho-voice-entitlement"), default: nil]
  }
}

/// Whether the RHOBEAR account may start a voice call, from the one ledger
/// (`GET /v1/voice/usage`; a dedicated entitlement route is NEEDS BACKEND —
/// until it exists, session refusals 402/429 record the limit here).
nonisolated enum RhoVoiceEntitlement: Equatable, Sendable {
  /// Usage answered; the account is in good standing as far as the gateway says.
  case entitled(RhoVoiceUsage)
  /// The gateway has no usage route: it predates gating; the session POST decides.
  case unknown
  /// The account hit a limit (402/429); the server's message names the fix.
  case limited(String)
  /// The account token was refused (401/403).
  case signInRequired

  /// Records a failed Rho call's refusal so the next route resolve reflects it.
  static func recordFailure(_ error: any Error, configuration: RhoVoiceConfiguration? = nil) {
    guard let rhoError = error as? RhoVoiceError else { return }
    let recorded: RhoVoiceEntitlement
    switch rhoError {
    case let .limited(message): recorded = .limited(message)
    case .signInRequired: recorded = .signInRequired
    default: return
    }
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    @Shared(.rhoVoiceEntitlement) var entitlement
    @Shared(.rhoVoiceUsage) var usage
    // The epoch lock is the transaction (RhoVoiceReadiness.publish takes it the
    // same way, epoch first): the configuration check, the new epoch and the
    // refusal land together, so no probe can publish in between.
    $epoch.withLock { current in
      if let configuration, RhoVoiceConfiguration.current() != configuration { return }
      current &+= 1
      $usage.withLock { $0 = nil }
      $entitlement.withLock { $0 = recorded }
    }
  }
}

nonisolated enum RhoVoiceReadinessCancelID { case probe }

/// Shared publication rules for launch, foreground and Settings probes. The
/// epoch fences same-configuration races; one accepted answer publishes its
/// catalog, entitlement, usage and reconciled selections together.
nonisolated enum RhoVoiceReadiness {
  static func begin() -> Int {
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    return $epoch.withLock { value in
      value &+= 1
      return value
    }
  }

  static func accepts(generation: Int, configuration: RhoVoiceConfiguration) -> Bool {
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    return epoch == generation && RhoVoiceConfiguration.current() == configuration
  }

  @discardableResult
  static func publish(
    generation: Int,
    configuration: RhoVoiceConfiguration,
    answer: RhoVoiceCatalogAnswer,
    entitlement: RhoVoiceEntitlement
  ) -> Bool {
    @Shared(.rhoVoiceReadinessEpoch) var epoch
    @Shared(.rhoVoiceCatalogAnswer) var storedAnswer
    @Shared(.rhoVoiceEntitlement) var storedEntitlement
    @Shared(.rhoVoiceUsage) var usage
    // The epoch lock is the transaction: begin() and recordFailure() take the
    // same lock first, so none can land between the check and the writes.
    return $epoch.withLock { current -> Bool in
      guard current == generation, RhoVoiceConfiguration.current() == configuration else { return false }
      if storedAnswer != answer { $storedAnswer.withLock { $0 = answer } }
      if storedEntitlement != entitlement { $storedEntitlement.withLock { $0 = entitlement } }
      let nextUsage: RhoVoiceUsage? = if case let .entitled(value) = entitlement { value } else { nil }
      if usage != nextUsage { $usage.withLock { $0 = nextUsage } }
      reconcileSelections(answer: answer)
      return true
    }
  }

  static func reconciledSelections(
    answer: RhoVoiceCatalogAnswer?, model: String, voice: String
  ) -> (model: String, voice: String) {
    var model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    var voice = voice.trimmingCharacters(in: .whitespacesAndNewlines)
    // Only an authoritative listed catalog invalidates a pick. Missing routes
    // and offline answers carry no evidence that a selection was retired.
    guard case let .listed(catalog)? = answer else { return (model, voice) }
    // Nil means that half of the catalog was absent, not that it was empty.
    if let engines = catalog.engines {
      let models = engines.flatMap { $0.models ?? [] }.map(\.id)
      if !model.isEmpty, !models.contains(model) { model = "" }
    }
    if let voices = catalog.voices, !voice.isEmpty, !voices.map(\.id).contains(voice) {
      voice = ""
    }
    return (model, voice)
  }

  private static func reconcileSelections(answer: RhoVoiceCatalogAnswer) {
    @Shared(.rhoVoiceModel) var model
    @Shared(.rhoVoice) var voice
    let reconciled = reconciledSelections(answer: answer, model: model, voice: voice)
    if model != reconciled.model { $model.withLock { $0 = reconciled.model } }
    if voice != reconciled.voice { $voice.withLock { $0 = reconciled.voice } }
  }
}

/// One engine the gateway offers (`GET /v1/voice/models`).
nonisolated struct RhoVoiceEngineInfo: Equatable, Sendable, Identifiable, Decodable {
  var id: String
  var title: String?
  var models: [RhoVoiceModelInfo]?

  /// The picker label: the server's title, else its ID.
  var displayTitle: String { title ?? id }
}

/// One brain model behind an engine (`deepseek-v4-flash` and friends live
/// server-side; the catalog names what the account may use).
nonisolated struct RhoVoiceModelInfo: Equatable, Sendable, Identifiable, Decodable {
  var id: String
  var title: String?
  /// `standard`/`premium` or the server's own tier label, for display only.
  var tier: String?

  var displayTitle: String { title ?? id }
}

/// One RHOBEAR voice (`GET /v1/voice/voices`): real voice IDs and names.
nonisolated struct RhoVoiceOption: Equatable, Sendable, Identifiable, Decodable {
  var id: String
  var title: String?
  var tier: String?

  var displayTitle: String { title ?? id }
}

/// What the configured gateway listed, merged from its models and voices
/// routes. Either route may be absent on an older gateway (`nil`).
nonisolated struct RhoVoiceCatalog: Equatable, Sendable {
  var engines: [RhoVoiceEngineInfo]?
  var voices: [RhoVoiceOption]?

  static let empty = Self(engines: nil, voices: nil)

  var isEmpty: Bool {
    (engines?.isEmpty ?? true) && (voices?.isEmpty ?? true)
  }
}

/// The catalog probe's answer: the catalog, or why there isn't one.
nonisolated enum RhoVoiceCatalogAnswer: Equatable, Sendable {
  case listed(RhoVoiceCatalog)
  /// The gateway has no catalog routes (404): it predates them.
  case unsupported
  /// No answer (offline, slow, unreadable): nothing is known.
  case noAnswer
  /// The gateway refused the account (401/403).
  case unauthorized

  var catalog: RhoVoiceCatalog? {
    if case let .listed(catalog) = self { return catalog }
    return nil
  }
}

/// Whether RHOBEAR Omni can start a call now, from configuration and the
/// catalog probe. This is the only availability source for the engine; UI and
/// routing both read it, so neither can show a fake ready state.
nonisolated enum RhoVoiceAvailability: Equatable, Sendable {
  /// No gateway URL configured, or no account token stored.
  case unconfigured
  /// Configured, but the catalog hasn't answered yet this run.
  case checking
  /// Configured; the gateway answered (a catalog, or a bare 404 gateway that
  /// still admits sessions — the session POST is the real gate).
  case ready
  /// The account was refused or the gateway can't be reached.
  case unavailable(String)

  static func resolve(
    gateway: String,
    token: String?,
    answer: RhoVoiceCatalogAnswer?,
    entitlement: RhoVoiceEntitlement? = nil
  ) -> Self {
    guard !gateway.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unconfigured }
    guard !(token ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unconfigured }
    // A refused session is fact, whatever the catalog said: limits and
    // sign-in failures stop the engine until Settings probes again.
    switch entitlement {
    case let .limited(message): return .unavailable(message)
    case .signInRequired:
      return .unavailable("The RHOBEAR account token wasn’t accepted. Sign in again in Settings › Voice.")
    case .entitled, .unknown, nil:
      break
    }
    switch answer {
    case nil: return .checking
    case .noAnswer: return .unavailable("Couldn’t reach the RHOBEAR gateway. Check the URL and your connection, then try again.")
    case .listed, .unsupported: return .ready
    case .unauthorized: return .unavailable("The RHOBEAR account token wasn’t accepted. Sign in again in Settings › Voice.")
    }
  }

  var isReady: Bool { self == .ready }

  /// Settings › Voice's RHOBEAR Omni row value: a status, not a control.
  var label: String {
    switch self {
    case .unconfigured: "Not Set Up"
    case .checking: "Checking…"
    case .ready: "Ready"
    case .unavailable: "Unavailable"
    }
  }
}

/// One account-bearing request's immutable gateway and credential pair. Calls
/// and probes capture this once; later Settings edits apply only to new work.
nonisolated struct RhoVoiceConfiguration: Equatable, Sendable {
  var gateway: String
  var baseURL: URL
  var token: String

  init?(gateway: String, token: String?) {
    let trimmedToken = (token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard let baseURL = rhoVoiceGatewayURL(gateway), !trimmedToken.isEmpty else { return nil }
    self.gateway = gateway.trimmingCharacters(in: .whitespacesAndNewlines)
    self.baseURL = baseURL
    self.token = trimmedToken
  }

  static func current() -> Self? {
    @Shared(.rhoVoiceCredential) var credential
    // One locked read is the complete request snapshot. Never combine it with
    // a second settings read, and never use a record whose origin is invalid.
    let snapshot = credential
    return Self(gateway: snapshot.gateway, token: snapshot.token)
  }

  /// Scheme, host and effective port define the credential origin. Paths do
  /// not broaden it, and a redirected response never validates another origin.
  func owns(_ url: URL?) -> Bool {
    guard let url, let scheme = url.scheme?.lowercased(), scheme == "https",
          url.host()?.lowercased() == baseURL.host()?.lowercased()
    else { return false }
    let left = url.port ?? 443
    let right = baseURL.port ?? 443
    return left == right
  }
}

/// Account-bearing Rho traffic is HTTPS only. There is deliberately no local
/// HTTP exception: development must use a separate nonproduction HTTPS origin.
nonisolated func rhoVoiceGatewayURL(_ configured: String) -> URL? {
  let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty,
        let components = URLComponents(string: trimmed),
        components.scheme?.lowercased() == "https",
        components.host?.isEmpty == false,
        components.user == nil, components.password == nil,
        components.query == nil, components.fragment == nil,
        components.path.isEmpty || components.path == "/",
        let url = components.url
  else { return nil }
  return url
}
