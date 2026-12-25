// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import SwiftUI

extension EnvironmentValues {
  @Entry var agentActivityScope: String? = nil
}

/// Our dotted orb (`RhoOrbAtWork`) for work beside the main run: a subagent, a
/// script, the background capsule, the Session sheet, an error row. What it
/// does comes from the app's own signals, looked at twice a second.
struct AgentActivityGlyph: View {
  var source: AgentActivitySource = .running
  var size: CGFloat = 20
  /// Hidden behind something that stands in for it: it holds still.
  var isPaused = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.5)) { context in
      let lab = AgentActivityLab.shared.override, now = context.date.timeIntervalSinceReferenceDate
      let activity = source.activity(at: now, lab: lab)
      RhoOrbAtWork(
        activity.orb, size: size, tools: source.counts(at: now, lab: lab).tool, showsWord: false,
        ink: ThemePalette.text, ball: ThemePalette.accent, good: ThemePalette.syntaxString, bad: ThemePalette.stopped,
        isHidden: isPaused || activity == .idle, isSettled: activity.isFinal
      )
      .orbAlone(size: size)
      .accessibilityLabel(activity.isFinal ? activity.label : "Running")
      .accessibilityValue(activity.isFinal ? "" : activity.label)
    }
    .frame(width: size, height: size)
    .allowsHitTesting(false)
  }
}

nonisolated extension AgentActivity {
  var orb: RhoOrbState {
    switch self {
    case .tool: .tool
    case .streaming: .writing
    case .waiting: .waiting
    case .done: .done
    case .failed: .failed
    case .idle, .startup, .thinking, .longWork, .handoff: .thinking
    }
  }
}
