import SwiftUI

/// The seven call moments the Rho orb shows. `RhoOrbConfig.rhoPhase` maps the
/// call onto them.
nonisolated enum RhoOrbPhase: Equatable, Sendable, CaseIterable {
  case sleeping, connecting, listening, speaking, bothSpeaking, thinking, confirming
}

/// What the agent's running tool does: it looks something up (scan), it works
/// (spark), or neither is clear (reasoning).
nonisolated enum RhoOrbToolAccent: Equatable, Sendable {
  case reasoning, scan, spark

  private static let scanWords: Set<String> = [
    "read", "reading", "grep", "glob", "search", "searching", "websearch", "web_search", "webfetch",
    "fetch", "look", "find", "list", "scan", "inspect", "check", "browse", "snapshot",
  ]
  private static let sparkWords: Set<String> = [
    "bash", "shell", "edit", "editing", "write", "writing", "run", "running", "apply", "patch",
    "execute", "click", "type", "press", "scroll", "drag", "computer", "update",
  ]

  /// The first keyword token in the tool name wins.
  static func classify(_ tool: String?) -> Self {
    guard let raw = tool?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return .reasoning }
    for token in raw.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }) {
      let word = token.lowercased()
      if scanWords.contains(word) { return .scan }
      if sparkWords.contains(word) { return .spark }
    }
    return .reasoning
  }
}

nonisolated struct RhoOrbConfig: Equatable {
  static let talkingLevel: Float = 0.06

  var mood: FloatingCallMood
  var isMuted: Bool
  var isSpeaking: Bool
  var scene: FloatingCallScene?
  /// The tool the agent is running: reading and searching look different from work.
  var tool: String?

  /// The orb's phase for this call moment: speech first, then a request,
  /// work, and an open, listening call.
  func rhoPhase(userLevel: Float) -> RhoOrbPhase {
    if let scene {
      switch scene {
      case .idle, .listening: return .listening
      case .agentSpeaking: return .speaking
      case .bothSpeaking: return isMuted ? .speaking : .bothSpeaking
      case .thinking: return .thinking
      case .needsInput: return .confirming
      }
    }
    if mood == .connecting { return .connecting }
    if mood == .ended { return .sleeping }
    let talking = !isMuted && userLevel > Self.talkingLevel
    if isSpeaking { return talking ? .bothSpeaking : .speaking }
    if mood == .needsInput { return .confirming }
    if mood == .thinking { return .thinking }
    return .listening
  }

  static var isUserTalking: Bool { VoiceAudioLevels.shared.snapshot().user > talkingLevel }

  /// How loud the voice that speaks is now, 0 to 1.
  var loudness: Double {
    let live = VoiceAudioLevels.shared.snapshot()
    return Double(isSpeaking ? live.assistant : live.user)
  }

  /// What our orb does for that moment.
  func work(userLevel: Float) -> RhoOrbState {
    switch rhoPhase(userLevel: userLevel) {
    case .sleeping, .listening: .listening
    case .connecting: .thinking
    case .speaking: .speaking
    case .bothSpeaking: .interrupted
    case .confirming: .waiting
    case .thinking:
      switch RhoOrbToolAccent.classify(tool) {
      case .scan: .searching
      case .spark: .tool
      case .reasoning: .thinking
      }
    }
  }
}

/// Which of our two orbs a call shows. Agents at work always show the dotted one.
nonisolated enum CallOrb: Equatable, Sendable {
  /// The dotted orb of agents at work (`RhoOrbAtWork`).
  case dotted
  /// A ball that fills its place, lit from inside (`LitOrb`).
  case lit

  /// The one switch: `.dotted` puts the call back to the orb it had.
  static let shown = CallOrb.lit
}

/// Where the orb sits in its view, in points: it stays within `radius` of `center`.
nonisolated struct RhoOrbBloom: Equatable, Sendable {
  var center: CGPoint
  var radius: CGFloat
  /// The orb fades out over `fade` points above this line.
  var bottom: CGFloat = .greatestFiniteMagnitude
  var fade: CGFloat = 0.5
  /// Dots from side to side of the lit orb: few on the small one, so each can be seen.
  var across = 43
}

/// The call's orb, our own (`CallOrb.shown`), where `bloom` says. What it does
/// follows the call; how strongly it moves follows the voice that speaks. The
/// call's words stand beside it, so VoiceOver skips it.
struct RhoOrbView: View {
  var config: RhoOrbConfig
  /// Nil fills the view, less a little.
  var bloom: RhoOrbBloom?
  var isHidden = false
  @State private var isUserTalking = false
  /// The one moment being shown: spoken over, then listening again.
  @State private var hasYielded = false

  var body: some View {
    let work = config.work(userLevel: isUserTalking ? 1 : 0)
    GeometryReader { proxy in
      let size = proxy.size
      let placed = bloom ?? RhoOrbBloom(
        center: CGPoint(x: size.width / 2, y: size.height / 2), radius: min(size.width, size.height) / 2 * 0.86, across: 27
      )
      orb(work == .interrupted && hasYielded ? .listening : work, placed)
      .position(placed.center)
      .mask { fade(placed, in: size) }
    }
    .accessibilityHidden(true)
    .task(id: config) { await listen() }
    .task(id: work) {
      hasYielded = false
      guard work == .interrupted, (try? await Task.sleep(for: .seconds(0.9))) != nil else { return }
      hasYielded = true
    }
    .onAppear { RhoOrbTunables.register() }
  }

  @ViewBuilder
  private func orb(_ work: RhoOrbState, _ placed: RhoOrbBloom) -> some View {
    switch CallOrb.shown {
    case .lit:
      LitOrb(work: work, isMuted: config.isMuted, radius: placed.radius, across: placed.across, isHidden: isHidden) { [config] in
        // A scripted scene has no voice: its light moves evenly.
        config.scene != nil ? 0.3 : config.isMuted && !config.isSpeaking ? 0 : config.loudness
      }
    case .dotted:
      RhoOrbAtWork(
        work, size: placed.radius * 2, isMuted: config.isMuted,
        showsWord: false, ink: ThemePalette.text, ball: ThemePalette.accent,
        isHidden: isHidden || config.mood == .ended, level: voice
      )
      .orbAlone(size: placed.radius * 2)
    }
  }

  /// Asked once per picture; nil (a scripted scene) moves evenly.
  private var voice: (() -> Double)? {
    config.scene == nil ? { [config] in config.loudness } : nil
  }

  /// Speaking over the agent is a moment of its own; every other state follows from the call.
  private func listen() async {
    guard config.scene == nil, config.isSpeaking, !config.isMuted else {
      isUserTalking = false
      return
    }
    while !Task.isCancelled {
      let talks = RhoOrbConfig.isUserTalking
      if talks != isUserTalking { isUserTalking = talks }
      try? await Task.sleep(for: .seconds(0.08))
    }
  }

  private func fade(_ placed: RhoOrbBloom, in size: CGSize) -> some View {
    let height = max(size.height, 1)
    let isWhole = placed.bottom >= height
    return LinearGradient(
      stops: [
        .init(color: .black, location: isWhole ? 1 : max(0, placed.bottom - placed.fade) / height),
        .init(color: isWhole ? .black : .clear, location: isWhole ? 1 : max(0, placed.bottom) / height),
      ],
      startPoint: .top, endPoint: .bottom
    )
  }
}
