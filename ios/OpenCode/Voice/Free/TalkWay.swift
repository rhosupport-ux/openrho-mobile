import Dependencies
import Foundation
import Sharing

/// What a call runs on: this device alone (Apple's hearing and voices, with the session's own model answering),
/// or a live voice model on the person's own key.
nonisolated enum TalkWay: String, Sendable {
  /// Nothing picked yet: free, unless a key or a voice provider was already set up.
  case automatic
  case free
  case ownKey

  static func isFree(_ way: Self, hasPhoneKey: Bool, voiceServer: VoiceServerChoice) -> Bool {
    @Dependency(\.freeTalk) var freeTalk
    guard freeTalk.isOffered() else { return false }
    return switch way {
    case .free: true
    case .ownKey: false
    case .automatic: !hasPhoneKey && voiceServer == .automatic
    }
  }
}

extension SharedKey where Self == AppStorageKey<TalkWay>.Default {
  nonisolated static var talkWay: Self {
    Self[.appStorage("talk-way"), default: .automatic]
  }
}

extension SharedKey where Self == AppStorageKey<Bool>.Default {
  /// The first tap on the wave said what a call is.
  nonisolated static var talkIntroduced: Self {
    Self[.appStorage("talk-introduced"), default: false]
  }
}

/// Whether this build offers the free way. The tests of the other ways start without it.
nonisolated struct FreeTalkClient: Sendable {
  /// On once three spoken turns and a cut-in have worked on a real device. Until then a wave without a voice
  /// behind it stays away (`SessionFeature.State.offersTalk`).
  static let ships = false

  var isOffered: @Sendable () -> Bool
}

nonisolated extension FreeTalkClient: DependencyKey {
  static let liveValue = Self(isOffered: {
#if DEBUG
    if VoiceLabDemo.isEnabled || VoiceLabDemo.hasStandInServer || VoiceLabDemo.labAPIKey != nil { return false }
    if ProcessInfo.processInfo.environment["OPENCODE_LAB_FREE_TALK"] == "1" { return true }
#endif
    return ships
  })
  static let testValue = Self(isOffered: { false })
}

nonisolated extension DependencyValues {
  var freeTalk: FreeTalkClient {
    get { self[FreeTalkClient.self] }
    set { self[FreeTalkClient.self] = newValue }
  }
}
