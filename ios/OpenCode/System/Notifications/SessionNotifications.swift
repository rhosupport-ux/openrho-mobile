import Dependencies
import Foundation
import Sharing
import UIKit
import UserNotifications

/// Where a tapped notification leads: a saved server and one of its sessions.
nonisolated struct NotificationDestination: Equatable, Sendable {
  var serverKey: String
  var sessionID: String

  var isValid: Bool {
    !serverKey.isEmpty && serverKey.utf8.count <= 512
      && sessionID.hasPrefix("ses") && sessionID.utf8.count <= 200
      && sessionID.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 }
  }
}

nonisolated enum NotificationPermission: Equatable, Sendable {
  case notDetermined, disabled, enabled
}

/// A kind of notification a person can leave out, under the computer's name for it.
nonisolated enum PushKind: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
  case needsYou = "needs-you"
  case finished, failed
  case otherAgents = "other-agents"
  case terminals

  var id: String { rawValue }

  var title: String {
    switch self {
    case .needsYou: "It Needs You"
    case .finished: "Finished"
    case .failed: "Something Went Wrong"
    case .otherAgents: "Your Own Claude or Codex Asks"
    case .terminals: "A Terminal Needs You"
    }
  }
}

/// This phone's choice for one computer.
nonisolated struct PushSetting: Codable, Equatable, Sendable {
  var isOn = true
  var off: Set<PushKind>? = nil

  /// The coarser choice of a computer that can't leave out single kinds.
  var level: String { leavesOut(.finished) && leavesOut(.failed) ? "attention" : "all" }

  /// `off` in one fixed order, as the computer is told.
  var offKinds: [String] { PushKind.allCases.filter(leavesOut).map(\.rawValue) }

  func leavesOut(_ kind: PushKind) -> Bool { off?.contains(kind) == true }

  func with(_ kind: PushKind, isOn: Bool) -> PushSetting {
    var next = self
    var kinds = off ?? []
    if isOn { kinds.remove(kind) } else { kinds.insert(kind) }
    next.off = kinds.isEmpty ? nil : kinds
    return next
  }
}

nonisolated struct NotificationPermissionClient: Sendable {
  var status: @Sendable () async -> NotificationPermission
  var request: @Sendable () async -> NotificationPermission
  var openSettings: @Sendable () async -> Bool
}

nonisolated extension NotificationPermissionClient: DependencyKey {
  static let liveValue = Self(
    status: { await SessionNotifications.shared.permissionStatus() },
    request: { await SessionNotifications.shared.requestPermission() },
    openSettings: {
      await Task { @MainActor in
        // The page it opens is where the badge can be turned on: look again
        // when the person is back.
        SessionNotifications.shared.refreshBadgeAuthorization()
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return false }
        return await ActiveScene.open(url)
      }.value
    }
  )
  static let testValue = Self(status: { .enabled }, request: { .enabled }, openSettings: { true })
}

/// This phone's notifications from a computer: its choice, and its sign-up for
/// the computer's own pushes.
nonisolated struct SessionNotificationsClient: Sendable {
  /// Whether this build has a relay and an APNs environment to offer at all.
  var isAvailable: Bool
  /// This phone's choice for a computer (by persistence ID).
  var setting: @MainActor @Sendable (String) -> PushSetting = { _ in PushSetting() }
  /// Saves the choice and tells the computer. False when it couldn't be told;
  /// the choice is then unchanged.
  var setSetting: @Sendable (OpenCodeServer, PushSetting) async -> PushTold = { _, _ in .told }
  /// Signs this phone up with a computer it's connected to, when notifications
  /// are on and allowed.
  var register: @Sendable (OpenCodeServer) async -> Void = { _ in }
  /// Whether the computer sends notifications at all; nil when it couldn't be asked.
  var isOffered: @Sendable (OpenCodeServer) async -> Bool? = { _ in true }
  /// Tells a computer which sessions are muted on this phone, so it sends no
  /// notifications for them.
  var syncMuted: @Sendable (OpenCodeServer) async -> Void = { _ in }
  /// Drops a removed computer's ref, callback and choice (by persistence ID),
  /// and tells that computer this phone is gone.
  var forget: @Sendable (String) async -> Void = { _ in }
  /// The random `ref` a computer's pushes carry, made and saved the first time it's asked for.
  var ref: @MainActor @Sendable (String) -> String = { _ in "" }
  /// Adds the badge to a permission granted before the app asked for it.
  var includeBadges: @Sendable () async -> Void = {}
  /// Tells notifications which session is on screen so its own don't show.
  var setVisibleSession: @MainActor @Sendable (_ shown: Bool, _ sessionID: String?) -> Void = { _, _ in }
  /// Whether the drawer button can show In-App Notices' label.
  var setShowsDrawerLabel: @MainActor @Sendable (Bool) -> Void = { _ in }
}

/// What came of telling a computer this phone's choice.
nonisolated enum PushTold: Equatable, Sendable {
  case told, failed
  /// Its OpenRho doesn't know phones' notifications yet: trying again changes nothing.
  case tooOld

  /// From away an older one refuses what it doesn't know instead of a 404, which on the way out only means the phone is gone.
  init(_ error: any Error, turningOn: Bool) {
    let error = error as? OpenCodeClientError
    self = error?.refusal == "machine_scope" || (turningOn && error?.statusCode == 404) ? .tooOld : .failed
  }
}

nonisolated extension SessionNotificationsClient: DependencyKey {
  static let liveValue = Self(
    isAvailable: SessionNotifications.isAvailable,
    setting: { SessionNotifications.shared.setting($0) },
    setSetting: { await SessionNotifications.shared.setSetting(server: $0, setting: $1) },
    register: { await SessionNotifications.shared.register(server: $0) },
    isOffered: { await SessionNotifications.shared.isOffered(server: $0) },
    syncMuted: { await SessionNotifications.shared.syncMuted(server: $0) },
    forget: { await SessionNotifications.shared.forget(serverKey: $0) },
    ref: { SessionNotifications.shared.ref(forServerKey: $0) },
    includeBadges: { await SessionNotifications.shared.includeBadges() },
    setVisibleSession: { shown, sessionID in
      let id = shown ? sessionID : nil
      if shown || SessionNotifications.shared.visibleSessionID == sessionID {
        SessionNotifications.shared.visibleSessionID = id
      }
    },
    setShowsDrawerLabel: { SessionNotifications.shared.showsDrawerLabel = $0 }
  )
  static let testValue = Self(isAvailable: true)
}

/// The device's notification keys (`NotificationKeyStore`). Keychain reads
/// cross to securityd, so every call runs off the main actor.
nonisolated struct NotificationKeysClient: Sendable {
  /// This phone's public key for `ref`, made the first time.
  var prepare: @Sendable (_ ref: String) async throws -> String
  var establish: @Sendable (_ ref: String, _ serverPublicKey: String) async throws -> Void
  var remove: @Sendable (_ ref: String) async throws -> Void
  /// The authenticated payload, or nil when the box or key doesn't hold.
  var verify: @Sendable (NotificationContent.Envelope) async -> NotificationContent.Verified?
}

nonisolated extension NotificationKeysClient: DependencyKey {
  static let liveValue = Self(
    prepare: { ref in try await offMain { try NotificationKeyStore.live.prepare(ref: ref) } },
    establish: { ref, serverKey in try await offMain { try NotificationKeyStore.live.establish(ref: ref, serverPublicKey: serverKey) } },
    remove: { ref in try await offMain { try NotificationKeyStore.live.remove(ref: ref) } },
    verify: { envelope in await offMain { NotificationContent.verify(envelope) } }
  )

  @concurrent
  private static func offMain<T: Sendable>(_ work: @Sendable () throws -> T) async rethrows -> T {
    try work()
  }

  static let testValue = Self(
    prepare: { _ in throw NotificationKeyStore.Failure.missingKey },
    establish: { _, _ in throw NotificationKeyStore.Failure.missingKey },
    remove: { _ in },
    verify: { _ in nil }
  )
}

nonisolated extension DependencyValues {
  var notificationKeys: NotificationKeysClient {
    get { self[NotificationKeysClient.self] }
    set { self[NotificationKeysClient.self] = newValue }
  }

  var notificationPermission: NotificationPermissionClient {
    get { self[NotificationPermissionClient.self] }
    set { self[NotificationPermissionClient.self] = newValue }
  }

  var sessionNotifications: SessionNotificationsClient {
    get { self[SessionNotificationsClient.self] }
    set { self[SessionNotificationsClient.self] = newValue }
  }
}

/// APNs registration, and this phone's sign-up at each computer's own push sender.
///
/// Privacy: the relay is stateless. It seals the APNs token, the build's APNs
/// environment, and a random per-computer `ref` into the callback URL itself, so
/// the computer never sees the token and the relay keeps nothing. The `ref` is
/// this phone's device ID on that computer and how a push finds its saved
/// computer: worked out from the keys both have since the phone was let in
/// (`KeyDoor.pushID`), else random; never from the computer's address or credentials.
///
/// Signing up (`OpenCodeClient.registerPushDevice`) gives the computer the
/// callback, this phone's level and its P-256 public key, and returns the
/// computer's. The computer seals each push with the derived key, so the relay
/// and APNs only carry a `v2` envelope.
@MainActor
final class SessionNotifications {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  static let shared = SessionNotifications()

  /// The session on screen while the app is in the foreground. Its own
  /// "finished" notifications aren't shown: you're already looking at it.
  var visibleSessionID: String?
  /// Whether the drawer button can show In-App Notices' label; beside an
  /// iPad's sidebar it can't, and banners show as with it Off.
  var showsDrawerLabel = true

  @Dependency(\.notificationKeys) private var keys
  @Dependency(\.openCodeClient) private var client
  @Dependency(\.keyDoor) private var keyDoor
  @Shared(.mutedSessionKeys) private var mutedSessionKeys

  /// How a notification arriving in the foreground shows.
  func presentation(for envelope: NotificationContent.Envelope?) async -> UNNotificationPresentationOptions {
    var sessionID: String?
    if let envelope { sessionID = await keys.verify(envelope)?.message.sessionID }
    return DeliveredNotifications.presentation(
      sessionID: sessionID,
      visibleSessionID: visibleSessionID,
      mode: InAppNoticeSettings.liveValue.mode().effective(showsDrawerLabel: showsDrawerLabel)
    )
  }

  /// The relay's origin from the build, or nil when this build has none.
  nonisolated static let relayURL: URL? = {
    guard let value = Bundle.main.object(forInfoDictionaryKey: "NotifyRelayURL") as? String,
          let url = URL(string: value.trimmingCharacters(in: .whitespaces)),
          url.scheme == "https", url.host() != nil else { return nil }
    return url
  }()

  // This value and aps-environment expand the same APNS_ENVIRONMENT build setting.
  nonisolated static let environment: String? = {
    let value = Bundle.main.object(forInfoDictionaryKey: "APNSEnvironment") as? String
    return value.flatMap { ["development", "production"].contains($0) ? $0 : nil }
  }()

  /// Whether this build can offer notifications at all.
  nonisolated static var isAvailable: Bool { relayURL != nil && environment != nil }

  var onOpen: (@MainActor (NotificationDestination) -> Void)? {
    didSet {
      if let onOpen, let pendingDestination {
        self.pendingDestination = nil
        onOpen(pendingDestination)
      }
    }
  }

  private var pendingDestination: NotificationDestination?
  private var confirmedToken: String?
  private var authorizationTask: Task<Bool, Never>?
  /// What each computer was last told, held under `gate`.
  private var registered: [String: Registered] = [:]
  /// The computers saved at launch and those talked to since, so a removal can tell one this phone is gone.
  private var knownServers: [String: OpenCodeServer] = [:]
  private var tokenWaiters: [UUID: CheckedContinuation<String?, Never>] = [:]
  private let gate = RegistrationGate()
  @Shared(.keychain("session-notification-callbacks")) private var saved = Saved()

  nonisolated struct Saved: Codable, Equatable, Sendable {
    /// Server persistence ID → its ref (`currentRef`).
    var refs: [String: String] = [:]
    /// Server persistence ID → its current callback.
    var callbacks: [String: Callback] = [:]
    /// Server persistence ID → this phone's choice, where it isn't the default.
    var settings: [String: PushSetting] = [:]
    /// Server persistence ID → refs this phone had there before, until that computer has dropped them: it would
    /// tell the person twice.
    var retired: [String: [String]] = [:]

    init(refs: [String: String] = [:], callbacks: [String: Callback] = [:], settings: [String: PushSetting] = [:]) {
      self.refs = refs
      self.callbacks = callbacks
      self.settings = settings
    }

    /// Saved by earlier builds before this phone had a choice per computer.
    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      refs = try container.decodeIfPresent([String: String].self, forKey: .refs) ?? [:]
      callbacks = try container.decodeIfPresent([String: Callback].self, forKey: .callbacks) ?? [:]
      settings = try container.decodeIfPresent([String: PushSetting].self, forKey: .settings) ?? [:]
      retired = try container.decodeIfPresent([String: [String]].self, forKey: .retired) ?? [:]
    }

    /// Takes the ref worked out for a server. One it was signed up with before is kept as retired.
    mutating func take(ref: String, for key: String) {
      guard refs[key] != ref else { return }
      if let old = refs[key], callbacks[key] != nil { retired[key, default: []].append(old) }
      retired[key]?.removeAll { $0 == ref }
      refs[key] = ref
      callbacks[key] = nil
    }

    /// The server a push's ref belongs to.
    func server(of ref: String) -> String? {
      refs.first { $0.value == ref }?.key ?? retired.first { $0.value.contains(ref) }?.key
    }

    /// The server's ref, made now when it has none.
    mutating func ref(for key: String) -> String {
      if let ref = refs[key] { return ref }
      let ref = UUID().uuidString.lowercased()
      refs[key] = ref
      return ref
    }
  }

  nonisolated struct Callback: Codable, Equatable, Sendable {
    var url: URL
    var expiresAt: Date
    var token: String
    var environment: String
    /// Public only. If a backup restores the callback without its device-only key,
    /// mint a fresh callback rather than trying to rebind the existing one.
    var phonePublicKey: String?

    func isReusable(token: String, environment: String, publicKey: String?, relay: URL?, now: Date) -> Bool {
      self.token == token && self.environment == environment && expiresAt.timeIntervalSince(now) > 3 * 24 * 60 * 60
        && (publicKey == nil || phonePublicKey == nil || phonePublicKey == publicKey)
        && SessionNotifications.isEncryptedCallback(url, relay: relay)
    }
  }

  private struct Registered {
    var callbackURL: URL
    var setting: PushSetting
    var checkAt: Date
  }

  private func withRegistration<T>(_ work: @MainActor () async -> T) async -> T {
    await gate.enter()
    let result = await work()
    await gate.leave()
    return result
  }

  /// The app uses `shared`; a test makes its own, with its own storage.
  init() {
    @SharedReader(.savedServers) var servers
    for server in servers { knownServers[server.persistenceID] = server }
    // A scene coming back active is the one hint that the person changed the
    // badge's permission in Settings: look at it again next time. The app's
    // one instance keeps its observer for good.
    _ = NotificationCenter.default.addObserver(
      forName: UIScene.didActivateNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.badgeAuthorization.refresh() }
    }
  }

  func permissionStatus() async -> NotificationPermission {
    let settings = await UNUserNotificationCenter.current().notificationSettings()
    switch settings.authorizationStatus {
    case .notDetermined: return .notDetermined
    case .authorized, .provisional, .ephemeral: return .enabled
    default: return .disabled
    }
  }

  func requestPermission() async -> NotificationPermission {
    if await permissionStatus() == .notDetermined {
      if authorizationTask == nil {
        authorizationTask = Task { [weak self] in
          defer { self?.authorizationTask = nil }
          return (try? await UNUserNotificationCenter.current().requestAuthorization(options: Self.authorizationOptions)) == true
        }
      }
      _ = await authorizationTask?.value
    }
    let status = await permissionStatus()
    if status == .enabled { UIApplication.shared.registerForRemoteNotifications() }
    // A prompt was answered: the badge's remembered answer is out of date.
    badgeAuthorization.refresh()
    return status
  }

  /// Alerts and sounds for finished runs, and the icon's badge for what
  /// Catch Up holds.
  nonisolated static let authorizationOptions: UNAuthorizationOptions = [.alert, .sound, .badge]

  private lazy var badgeAuthorization = BadgeAuthorization(
    settings: {
      let settings = await UNUserNotificationCenter.current().notificationSettings()
      return (settings.authorizationStatus, settings.badgeSetting)
    },
    request: { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: SessionNotifications.authorizationOptions) }
  )

  /// Adds the badge to a permission granted before the app asked for it
  /// (`BadgeAuthorization`).
  func includeBadges() async {
    await badgeAuthorization.include()
  }

  /// The notification center's badge answer may have changed.
  func refreshBadgeAuthorization() {
    badgeAuthorization.refresh()
  }

  /// The random `ref` a computer's pushes carry, made and saved the first time
  /// it's asked for, so the badge ledger and the callback minted later seal
  /// the same one.
  func ref(forServerKey key: String) -> String {
    $saved.withLock { $0.ref(for: key) }
  }

  /// The random `ref` a computer's pushes carry; nil until this phone signs up with it.
  func savedRef(_ key: String) -> String? {
    saved.refs[key]
  }

  /// This phone's choice for a computer; the default when it has none.
  func setting(_ serverKey: String) -> PushSetting {
    saved.settings[serverKey] ?? PushSetting()
  }

  /// Tells `server` the choice, then saves it; off removes this phone from it.
  /// Anything but `told` leaves the choice as it was.
  func setSetting(server: OpenCodeServer, setting wanted: PushSetting) async -> PushTold {
    let key = server.persistenceID
    remember(server)
    return await withRegistration {
      let told = await tell(server, key: key, setting: wanted, force: true)
      if told == .told { $saved.withLock { $0.settings[key] = wanted } }
      return told
    }
  }

  /// Signs this phone up with `server` with its saved choice, when notifications
  /// are on and allowed. A computer already told the same thing is asked again
  /// a day later.
  func register(server: OpenCodeServer) async {
    let key = server.persistenceID
    remember(server)
    await withRegistration {
      let setting = setting(key)
      if setting.isOn { _ = await tell(server, key: key, setting: setting, force: false) }
    }
  }

  private func tell(_ server: OpenCodeServer, key: String, setting: PushSetting, force: Bool) async -> PushTold {
    do {
      if setting.isOn {
        return await signUp(server, key: key, setting: setting, force: force)
      }
      if let ref = savedRef(key) {
        try await client.removePushDevice(server, ref)
      }
      registered.removeValue(forKey: key)
      return .told
    } catch {
      AppLog.app.notice("Push device not updated: \((error as? OpenCodeClientError)?.logSummary ?? "client error")")
      return PushTold(error, turningOn: setting.isOn)
    }
  }

  private func signUp(_ server: OpenCodeServer, key: String, setting: PushSetting, force: Bool) async -> PushTold {
    // No relay, no sign-up: no permission read, no push token, no key.
    guard let relay = Self.relayURL, let environment = Self.environment else { return .failed }
    guard await permissionStatus() == .enabled else { return .failed }
    UIApplication.shared.registerForRemoteNotifications()
    guard let token = await waitForToken(), !Task.isCancelled else { return .failed }
    let ref = await currentRef(server, key: key)
    guard let publicKey = try? await keys.prepare(ref) else { return .failed }
    // Forgotten while the key was made: don't leave it behind.
    guard saved.refs[key] == ref else {
      try? await keys.remove(ref)
      return .failed
    }
    var callback = saved.callbacks[key]
    if callback == nil || callback?.isReusable(
      token: token, environment: environment, publicKey: publicKey, relay: relay, now: Date()
    ) != true {
      guard let minted = await Self.mint(token: token, environment: environment, ref: ref),
            !Task.isCancelled, saved.refs[key] == ref else { return .failed }
      let made = Callback(
        url: minted.url, expiresAt: minted.expiresAt, token: token, environment: environment, phonePublicKey: publicKey
      )
      $saved.withLock { $0.callbacks[key] = made }
      callback = made
    }
    guard let callback else { return .failed }
    let last = registered[key]
    if !force, let last, last.callbackURL == callback.url, last.setting == setting, last.checkAt > Date() {
      return .told
    }
    do {
      let serverKey = try await client.registerPushDevice(
        server, ref, callback.url, callback.expiresAt, publicKey, PairedDeviceName.current,
        setting.level, setting.offKinds
      )
      try await keys.establish(ref, serverKey)
    } catch {
      AppLog.app.notice("Push device not signed up: \((error as? OpenCodeClientError)?.logSummary ?? "key or client error")")
      return PushTold(error, turningOn: true)
    }
    // Only a computer that answered its public key and took ours counts as signed up.
    registered[key] = Registered(callbackURL: callback.url, setting: setting, checkAt: Date().addingTimeInterval(86_400))
    AppLog.app.info("Push device signed up")
    await dropRetired(server, key: key)
    await syncMuted(server, key: key, ref: ref)
    return .told
  }

  /// This phone's ref at `server`: the one worked out from both keys once the computer let it in, else the saved one.
  func currentRef(_ server: OpenCodeServer, key: String) async -> String {
    if let worked = await keyDoor.pushID(server) {
      if saved.refs[key] != worked { registered.removeValue(forKey: key) }
      $saved.withLock { $0.take(ref: worked, for: key) }
    }
    return ref(forServerKey: key)
  }

  /// Has the computer drop the refs this phone had there before. One it can't be told of now is tried again with the
  /// next sign-up; until then its notices still open.
  func dropRetired(_ server: OpenCodeServer, key: String) async {
    for ref in saved.retired[key] ?? [] {
      do throws(OpenCodeClientError) {
        try await client.removePushDevice(server, ref)
      } catch {
        guard error.statusCode == 404 else { continue }
      }
      $saved.withLock { $0.retired[key]?.removeAll { $0 == ref } }
      try? await keys.remove(ref)
    }
  }

  /// Makes this phone's muted sessions on `server` match `@Shared(.mutedSessionKeys)`.
  func syncMuted(server: OpenCodeServer) async {
    let key = server.persistenceID
    remember(server)
    guard let ref = savedRef(key), setting(key).isOn else { return }
    await withRegistration {
      await syncMuted(server, key: key, ref: ref)
    }
  }

  private func syncMuted(_ server: OpenCodeServer, key: String, ref: String) async {
    do {
      guard let told = try await client.mutedPushSessions(server, ref) else { return }
      let prefix = key + "|"
      let muted = Set(mutedSessionKeys.compactMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil })
      for sessionID in muted.subtracting(told) {
        try await client.setPushSessionMuted(server, ref, sessionID, true)
      }
      for sessionID in told.subtracting(muted) {
        try await client.setPushSessionMuted(server, ref, sessionID, false)
      }
    } catch {
      AppLog.app.notice("Muted sessions not synced: \((error as? OpenCodeClientError)?.logSummary ?? "client error")")
    }
  }

  /// Whether the computer sends notifications at all; nil when it couldn't be asked.
  func isOffered(server: OpenCodeServer) async -> Bool? {
    remember(server)
    do {
      return try await client.offersPush(server)
    } catch {
      return nil
    }
  }

  /// Forgets a removed computer's ref, callback and choice, and tells it this
  /// phone is gone. The telling is one try and never waited for.
  func forget(serverKey key: String) async {
    await withRegistration {
      registered.removeValue(forKey: key)
      let refs = [savedRef(key)].compactMap(\.self) + (saved.retired[key] ?? [])
      if let server = knownServers.removeValue(forKey: key), !refs.isEmpty {
        let client = self.client
        Task { for ref in refs { try? await client.removePushDevice(server, ref) } }
      }
      $saved.withLock { saved in
        saved.refs[key] = nil
        saved.callbacks[key] = nil
        saved.settings[key] = nil
        saved.retired[key] = nil
      }
      for ref in refs { try? await keys.remove(ref) }
    }
  }

  private func remember(_ server: OpenCodeServer) {
    knownServers[server.persistenceID] = server
  }

  func didRegister(deviceToken: Data) {
    guard !deviceToken.isEmpty else { return }
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    confirmedToken = token
    finishTokenWaiters(with: token)
  }

  func registrationFailed() {
    confirmedToken = nil
    finishTokenWaiters(with: nil)
    AppLog.app.debug("Remote notification registration unavailable.")
  }

  /// A push's authenticated payload, decrypted off the main actor.
  func verify(_ envelope: NotificationContent.Envelope) async -> NotificationContent.Verified? {
    await keys.verify(envelope)
  }

  /// Routes a tapped notification's `ref` to the computer it was minted for.
  func open(ref: String, sessionID: String) {
    guard let serverKey = saved.server(of: ref) else { return }
    let destination = NotificationDestination(serverKey: serverKey, sessionID: sessionID)
    guard destination.isValid else { return }
    if let onOpen { onOpen(destination) } else { pendingDestination = destination }
  }

  func open(ref: String, terminal: String) {
    guard let server = saved.server(of: ref) else { return }
    SystemActionInbox.shared.post(SystemAction(destination: .terminal(server: SessionDirectory.serverKey(for: server), key: terminal)))
  }

  private func waitForToken() async -> String? {
    if let confirmedToken { return confirmedToken }
    let id = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        guard !Task.isCancelled else {
          continuation.resume(returning: nil)
          return
        }
        tokenWaiters[id] = continuation
        Task { [weak self] in
          try? await Task.sleep(for: .milliseconds(1500))
          self?.tokenWaiters.removeValue(forKey: id)?.resume(returning: nil)
        }
      }
    } onCancel: {
      Task { @MainActor [weak self] in
        self?.tokenWaiters.removeValue(forKey: id)?.resume(returning: nil)
      }
    }
  }

  private func finishTokenWaiters(with token: String?) {
    let waiters = tokenWaiters.values
    tokenWaiters.removeAll()
    for waiter in waiters { waiter.resume(returning: token) }
  }

  /// Pin the whole origin and the v2 route for both minted URLs and cached entries:
  /// an old URL would make an old plugin POST the alert text to the relay.
  nonisolated static func isEncryptedCallback(_ url: URL, relay: URL? = relayURL) -> Bool {
    guard let relay, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          parts.scheme == "https", parts.host?.lowercased() == relay.host()?.lowercased(),
          (parts.port ?? 443) == (relay.port ?? 443), parts.user == nil, parts.password == nil,
          parts.query == nil, parts.fragment == nil else { return false }
    let prefix = "/v2/notify/"
    guard parts.percentEncodedPath.hasPrefix(prefix) else { return false }
    let token = parts.percentEncodedPath.dropFirst(prefix.count).utf8
    return (1...1024).contains(token.count) && token.allSatisfy {
      (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
    }
  }

  /// `POST /v2/register` on the relay. Fails open within three seconds, never
  /// follows a redirect, and sends nothing but the token, environment, and ref.
  @concurrent
  nonisolated private static func mint(token: String, environment: String, ref: String) async -> (url: URL, expiresAt: Date)? {
    nonisolated struct Input: Encodable { var token: String; var environment: String; var ref: String }
    nonisolated struct Output: Decodable { var callbackURL: URL; var expiresAt: Date }
    guard let relayURL, let body = try? JSONEncoder().encode(Input(token: token, environment: environment, ref: ref))
    else { return nil }
    var request = URLRequest(url: relayURL.appending(path: "v2/register"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForResource = 3
    configuration.waitsForConnectivity = false
    configuration.urlCredentialStorage = nil
    configuration.httpCookieStorage = nil
    let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    do {
      let (data, response) = try await session.data(for: request)
      guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { return nil }
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601withFractionalSeconds
      let output = try decoder.decode(Output.self, from: data)
      guard isEncryptedCallback(output.callbackURL, relay: relayURL), output.expiresAt > Date() else { return nil }
      return (output.callbackURL, output.expiresAt)
    } catch {
      // Never log the token, the callback URL, or the response.
      AppLog.app.debug("Notification relay unavailable.")
      return nil
    }
  }

  nonisolated private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
}

/// One sign-up, choice change or removal at a time, as a lock would: a change
/// while a sign-up is in flight waits for it.
private actor RegistrationGate {
  private var busy = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  func enter() async {
    if !busy {
      busy = true
      return
    }
    await withCheckedContinuation { waiting.append($0) }
  }

  func leave() {
    if waiting.isEmpty {
      busy = false
    } else {
      waiting.removeFirst().resume()
    }
  }
}

nonisolated private extension JSONDecoder.DateDecodingStrategy {
  /// The relay writes `Date.toISOString()`, which carries milliseconds.
  static let iso8601withFractionalSeconds = custom { decoder in
    let value = try decoder.singleValueContainer().decode(String.self)
    if let date = try? Date(value, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) { return date }
    if let date = try? Date(value, strategy: .iso8601) { return date }
    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid date"))
  }
}

/// The notification center calls these on the main thread and its completion
/// handlers must be called there too: a `nonisolated async` variant finishes
/// on a background executor and UIKit aborts the launch (TestFlight 169).
/// Keychain work awaits off the main actor; the handlers still run on it.
final class NotificationAppDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    // iOS wants these before the launch ends, also when it starts the app in the background.
    if !isTesting { PhoneMailSchedule.register() }
    return true
  }

  /// A quick action that launched the app arrives here; one tapped while it
  /// runs reaches `SystemSceneDelegate`.
  func application(
    _ application: UIApplication,
    configurationForConnecting connectingSceneSession: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    if let action = options.shortcutItem?.systemAction {
      SystemActionInbox.shared.post(action)
    }
    // A window opened on a session (Multiple Windows on iPad).
    SceneWindows.noteConnecting(options.userActivities)
    let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
    configuration.delegateClass = SystemSceneDelegate.self
    return configuration
  }

  /// iOS woke the app because pieces of a model file arrived while it slept.
  func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
    guard PhoneModelsClient.handlesBackgroundSession(identifier) else { return completionHandler() }
    PhoneModelsClient.handleBackgroundEvents(completion: completionHandler)
  }

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    SessionNotifications.shared.didRegister(deviceToken: deviceToken)
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
    SessionNotifications.shared.registrationFailed()
  }

  /// A silent push: a `clear` takes its notifications away. The handler is
  /// called whatever the box holds.
  func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    Task { @MainActor in
      defer { completionHandler(.newData) }
      guard let envelope = NotificationContent.Envelope(userInfo),
            let verified = await SessionNotifications.shared.verify(envelope),
            verified.message.type == "clear" else { return }
      await DeliveredNotifications.clear(verified.message, ref: verified.ref)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return completionHandler() }
    // The share sheet's "sent" notification opens the session it sent to,
    // through the same router as links and quick actions.
    let request = response.notification.request
    if PhoneMailNotice.isOurs(request) {
      SystemActionInbox.shared.post(SystemAction(destination: .mail))
      return completionHandler()
    }
    if !(request.trigger is UNPushNotificationTrigger), let share = ShareConversation.destination(in: request.content.userInfo) {
      SystemActionInbox.shared.post(SystemAction(serverKey: share.serverKey, destination: .session(share.sessionID)))
      return completionHandler()
    }
    guard let envelope = NotificationContent.Envelope(request.content.userInfo) else { return completionHandler() }
    Task { @MainActor in
      defer { completionHandler() }
      // Without a session, or a box that doesn't open, the app just opens.
      guard let verified = await SessionNotifications.shared.verify(envelope) else { return }
      if let sessionID = verified.message.sessionID {
        SessionNotifications.shared.open(ref: verified.ref, sessionID: sessionID)
      } else if let terminal = verified.message.terminal {
        SessionNotifications.shared.open(ref: verified.ref, terminal: terminal)
      } else if let app = verified.message.agent?.appURL {
        _ = await UIApplication.shared.open(app, options: [.universalLinksOnly: true])
      }
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    // The one on screen doesn't notify. Other sessions do, as a banner, or,
    // while In-App Notices is on, only in Notification Center.
    let envelope = NotificationContent.Envelope(notification.request.content.userInfo)
    Task { @MainActor in
      completionHandler(await SessionNotifications.shared.presentation(for: envelope))
    }
  }
}
