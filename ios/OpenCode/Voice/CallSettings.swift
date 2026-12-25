// OpenRho origin: new file.
import ComposableArchitecture
import SwiftUI

/// A choice in Settings › Voice that a call reads once, as it starts.
nonisolated enum CallSetting: Sendable {
  case talk, provider, delegator, voice, turns
}

/// What a call reads once, as it starts: changed while it runs, each counts
/// from the next call. What counts at once (the call's sounds, who reads
/// answers aloud and how fast, who writes dictation down) isn't here.
nonisolated struct CallSettings: Equatable, Sendable {
  var way: TalkWay
  var engine: VoiceEngine
  var provider: ServerVoiceProvider
  var server: VoiceServerChoice
  var delegator: VoiceDelegatorChoice
  var voice: CallVoice
  var rhoVoice: String
  var turns: VoiceTurns

  /// As they are saved now.
  @MainActor static var now: Self {
    @Shared(.talkWay) var way
    @Shared(.voiceEngine) var engine = .gptLive
    @Shared(.serverVoiceProvider) var provider = .openAI
    @Shared(.voiceServerChoice) var server
    @Shared(.voiceDelegatorChoice) var delegator = .builtIn
    @Shared(.callVoice) var voice = .default
    @Shared(.rhoVoice) var rhoVoice
    @Shared(.voiceTurns) var turns
    return Self(way: way, engine: engine, provider: provider, server: server, delegator: delegator, voice: voice, rhoVoice: rhoVoice, turns: turns)
  }

  /// What differs from `started`, as far as it changes a call that runs on these.
  func changes(from started: Self) -> Set<CallSetting> {
    var changed: Set<CallSetting> = []
    if way != started.way || engine != started.engine { changed.insert(.talk) }
    if way == .free, started.way == .free { return changed }
    if provider != started.provider || server != started.server { changed.insert(.provider) }
    if delegator != started.delegator { changed.insert(.delegator) }
    if engine == .rhobearOmni ? rhoVoice != started.rhoVoice : voice != started.voice { changed.insert(.voice) }
    if engine == .realtime, turns != started.turns { changed.insert(.turns) }
    return changed
  }
}

/// Under a choice saved while a call runs that only the next call reads: it
/// says so and calls again in the same chat. Nothing with no call, once the
/// call runs on the choice, or once it is set back.
struct CallWaitsNote: View {
  let settings: Set<CallSetting>
  let restart: () -> Void
  @Shared(.talkWay) private var way
  @Shared(.voiceEngine) private var engine = .gptLive
  @Shared(.serverVoiceProvider) private var provider = .openAI
  @Shared(.voiceServerChoice) private var server
  @Shared(.voiceDelegatorChoice) private var delegator = .builtIn
  @Shared(.callVoice) private var voice = .default
  @Shared(.rhoVoice) private var rhoVoice
  @Shared(.voiceTurns) private var turns

  init(_ settings: CallSetting..., restart: @escaping () -> Void) {
    self.settings = Set(settings)
    self.restart = restart
  }

  private var isWaiting: Bool {
    guard let started = FloatingCallCenter.shared.callSettings else { return false }
    let saved = CallSettings(way: way, engine: engine, provider: provider, server: server, delegator: delegator, voice: voice, rhoVoice: rhoVoice, turns: turns)
    return !saved.changes(from: started).isDisjoint(with: settings)
  }

  var body: some View {
    if isWaiting {
      VStack(alignment: .leading, spacing: 4) {
        Text("Saved. Restart the call to use it.")
          .font(.footnote)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("voice-waits-for-call")
        Button("Restart call", action: restart)
          .buttonStyle(.borderless)
          .frame(minHeight: 44)
          .accessibilityIdentifier("voice-restart-call")
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .task { AccessibilityNotification.Announcement("Saved. Restart the call to use it.").post() }
    }
  }
}
