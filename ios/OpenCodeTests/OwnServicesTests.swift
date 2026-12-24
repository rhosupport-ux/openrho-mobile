import ComposableArchitecture
import Foundation
import Sharing
import Testing
@testable import OpenCode

/// OpenRho's own privacy policy and support, and no upstream relay or feedback inbox
/// (Project.swift NOTIFY_RELAY_URL and BELLHOP_REPORT_KEY; privacy policy #p-openrho).
@MainActor
struct OwnServicesTests {
  @Test func linksAreOpenRhos() {
    #expect(AppLinks.privacyPolicy.absoluteString == "https://rhobear.ai/privacy.html#p-openrho")
    #expect(AppLinks.support.absoluteString == "mailto:support@rhobear.ai")
    #expect(AppLinks.support.absoluteString == "mailto:\(AppLinks.supportAddress)")
  }

  /// The MIT license asks for its notice inside the app.
  @Test func theAppCarriesItsLicenses() {
    let parts = LicensesView.parts()
    #expect(parts.first?.hasPrefix("OpenCode Mobile") == true)
    #expect(parts.first?.contains("Copyright (c) 2026 Anomaly") == true)
    for name in ["sherpa-onnx", "ONNX Runtime", "Alba MacKenna", "swift-composable-architecture", "WebRTC"] {
      #expect(parts.contains { $0.contains(name) }, "\(name)")
    }
  }

  @Test func noUpstreamRelayOrFeedbackInbox() {
    #expect(SessionNotifications.relayURL == nil)
    #expect(!SessionNotifications.isAvailable)
    #expect(FeedbackConfiguration.reportKey == nil)
    #expect(!FeedbackConfiguration.isAvailable)
  }

  /// No relay and no APNs environment: no permission read, no token, no key,
  /// no request, and the choice isn't saved either.
  @Test func withoutASenderAddressNothingIsAskedOrSent() async {
    let server = OpenCodeServer(url: "https://quiet.example", username: "", password: "")
    let key = server.persistenceID
    let signedUp = LockIsolated(false)
    let keyMade = LockIsolated(false)
    await withDependencies {
      $0.openCodeClient.registerPushDevice = { _, _, _, _, _, _, _, _ throws(OpenCodeClientError) in
        signedUp.setValue(true)
        return "server-public"
      }
      $0.notificationKeys.prepare = { _ in
        keyMade.setValue(true)
        return "phone-public"
      }
    } operation: {
      await SessionNotifications.shared.register(server: server)
      #expect(await SessionNotifications.shared.setSetting(
        server: server, setting: PushSetting(isOn: true, off: [.finished])
      ) == .failed)
    }
    #expect(!signedUp.value)
    #expect(!keyMade.value)
    #expect(SessionNotifications.shared.setting(key) == PushSetting(), "A computer that wasn't told keeps the choice as it was")
  }

  @Test func turningNotificationsOffRemovesThePhone() async {
    let server = OpenCodeServer(url: "https://off.example", username: "", password: "")
    let key = server.persistenceID
    let ref = SessionNotifications.shared.ref(forServerKey: key)
    let removed = LockIsolated<[String]>([])
    await withDependencies {
      $0.openCodeClient.removePushDevice = { _, ref in removed.withValue { $0.append(ref) } }
    } operation: {
      #expect(await SessionNotifications.shared.setSetting(
        server: server, setting: PushSetting(isOn: false)
      ) == .told)
    }
    #expect(removed.value == [ref])
    #expect(SessionNotifications.shared.setting(key) == PushSetting(isOn: false))
    await withDependencies {
      $0.openCodeClient.removePushDevice = { _, _ in }
    } operation: {
      await SessionNotifications.shared.forget(serverKey: key)
    }
    #expect(SessionNotifications.shared.savedRef(key) == nil)
  }

  @Test func onlyAComputerThatDoesNotKnowNotificationsIsTooOld() {
    let refused = OpenCodeClientError(message: "Forbidden", statusCode: 403, refusal: "machine_scope")
    let missing = OpenCodeClientError(message: "Not found", statusCode: 404)
    #expect(PushTold(refused, turningOn: true) == .tooOld && PushTold(refused, turningOn: false) == .tooOld)
    #expect(PushTold(missing, turningOn: true) == .tooOld && PushTold(missing, turningOn: false) == .failed)
    #expect(PushTold(OpenCodeClientError(message: "No"), turningOn: true) == .failed)
  }

  /// Muting a chat tells the computer, and unmuting lifts it; chats on another
  /// computer are not this one's to mute.
  @Test func mutedChatsAreToldToTheComputerAndLiftedWhenUnmuted() async {
    let server = OpenCodeServer(url: "https://mute.example", username: "", password: "")
    let key = server.persistenceID
    let notifications = SessionNotifications()
    _ = notifications.ref(forServerKey: key)
    @Shared(.mutedSessionKeys) var muted: Set<String>
    $muted.withLock { $0 = ["\(key)|ses_1", "\(key)|ses_2", "another|\(key)"] }
    defer { $muted.withLock { $0 = [] } }
    let told = LockIsolated<[String]>([])
    await withDependencies {
      $0.openCodeClient.mutedPushSessions = { _, _ in ["ses_2", "ses_3"] }
      $0.openCodeClient.setPushSessionMuted = { _, _, sessionID, isMuted in
        told.withValue { $0.append("\(sessionID)=\(isMuted)") }
      }
    } operation: {
      await notifications.syncMuted(server: server)
    }
    #expect(told.value.sorted() == ["ses_1=true", "ses_3=false"])
    await withDependencies {
      $0.openCodeClient.removePushDevice = { _, _ in }
    } operation: {
      await notifications.forget(serverKey: key)
    }
  }

  @Test func theKindsLeftOutAreToldInOneOrder() throws {
    #expect(PushSetting().offKinds.isEmpty && PushSetting().level == "all")
    let quiet = PushSetting().with(.failed, isOn: false).with(.finished, isOn: false)
    #expect(quiet.offKinds == ["finished", "failed"] && quiet.level == "attention")
    #expect(quiet.with(.failed, isOn: true).level == "all")
    #expect(quiet.with(.failed, isOn: true).with(.finished, isOn: true) == PushSetting())
    let before = try JSONDecoder().decode(PushSetting.self, from: Data(#"{"isOn":false,"level":"all"}"#.utf8))
    #expect(before == PushSetting(isOn: false))
  }

  @Test func aPhoneSavedByAnEarlierBuildDecodesWithoutItsChoice() throws {
    let earlier = Data(#"{"refs":{"kit|https://saved.example":"ref-1"},"callbacks":{}}"#.utf8)
    let saved = try JSONDecoder().decode(SessionNotifications.Saved.self, from: earlier)
    #expect(saved.refs["kit|https://saved.example"] == "ref-1")
    #expect(saved.settings.isEmpty)

    var current = SessionNotifications.Saved()
    current.settings["kit|https://saved.example"] = PushSetting(isOn: false, off: [.finished])
    let roundTripped = try JSONDecoder().decode(SessionNotifications.Saved.self, from: JSONEncoder().encode(current))
    #expect(roundTripped == current)
  }

  /// Let in, the phone goes by the id both sides work out; the random one it had is dropped at the computer, and its
  /// notices still open until then.
  @Test func aPhoneThatIsLetInTakesItsWorkedOutIDAndDropsTheOldOne() async {
    let first = OpenCodeServer(url: "https://one.example", username: "", password: "")
    let second = OpenCodeServer(url: "https://two.example", username: "", password: "")
    let removed = LockIsolated<[String]>([])
    let isReachable = LockIsolated(false)
    await withDependencies {
      $0.keyDoor.pushID = { "id-of-\($0.persistenceID)" }
      $0.openCodeClient.removePushDevice = { _, ref throws(OpenCodeClientError) in
        guard isReachable.value else { throw OpenCodeClientError(message: "away") }
        removed.withValue { $0.append(ref) }
      }
    } operation: {
      let notifications = SessionNotifications.shared
      let one = await notifications.currentRef(first, key: first.persistenceID)
      let two = await notifications.currentRef(second, key: second.persistenceID)
      #expect(one == "id-of-\(first.persistenceID)")
      #expect(one != two, "one phone, two computers, two ids")
      await notifications.dropRetired(first, key: first.persistenceID)
      #expect(removed.value.isEmpty, "never signed up under another id: nothing to drop")
      isReachable.setValue(true)
      await notifications.forget(serverKey: first.persistenceID)
      await notifications.forget(serverKey: second.persistenceID)
    }
  }

  @Test func anIDThatWasSignedUpIsKeptUntilTheComputerDroppedIt() {
    var saved = SessionNotifications.Saved()
    let old = saved.ref(for: "kit")
    saved.callbacks["kit"] = .init(url: URL(string: "https://relay.example/v2/notify/x")!, expiresAt: .now, token: "t", environment: "production")
    saved.take(ref: "worked-out", for: "kit")
    #expect(saved.refs["kit"] == "worked-out")
    #expect(saved.callbacks["kit"] == nil, "the relay's address carries the old id")
    #expect(saved.retired["kit"] == [old])
    #expect(saved.server(of: old) == "kit")
    #expect(saved.server(of: "worked-out") == "kit")
    saved.take(ref: "worked-out", for: "kit")
    #expect(saved.retired["kit"] == [old])
  }
}
