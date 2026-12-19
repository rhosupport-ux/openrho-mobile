import SwiftUI

nonisolated enum StarterPromptTunables {
  static let headerGap = Tunable<CGFloat>("starterPrompts.headerGap", "Header to prompts", default: 2, in: 0...12, step: 1)
  static let listGap = Tunable<CGFloat>("starterPrompts.listGap", "Prompts to projects", default: 12, in: 0...32, step: 1)
}

extension SessionFeature.State {
  /// The first computer's ready session (t485): questions any project can
  /// answer from its files alone, so the first send shows the agent reading
  /// and replying.
  static let firstSessionStarters = [
    "What does this project do?",
    "Give me a quick tour of the code",
    "What changed here recently?",
  ]

  /// The first computer's ready session when no project folder exists yet
  /// (a brand-new home-folder or 0-project server with no sessions).
  static let firstHomeSessionStarters = [
    "Help me get set up with OpenCode",
    "What can you help me with?",
    "Help me organize a list or plan",
  ]

  /// Once there's something to send, the starter prompts retire for good:
  /// erasing it doesn't bring them back.
  var composingRetiresStarterPrompts: Bool {
    !starterPrompts.isEmpty && hasPromptContent
  }
}

/// Starter prompts above a draft's recent projects. A tap types the prompt
/// into the composer for the person to send; composing, they fade away.
struct StarterPromptList: View {
  var prompts: [String]
  var onPick: (String) -> Void
  @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 22
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    VStack(alignment: .leading, spacing: StarterPromptTunables.headerGap.value) {
      Text("Try Asking")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.leading, 17)
        .modifier(StarterTextReveal(line: 0))
        .accessibilityAddTraits(.isHeader)
      ForEach(Array(prompts.enumerated()), id: \.element) { index, prompt in
        Button { onPick(prompt) } label: {
          HStack(spacing: 12) {
            Image(systemName: "text.bubble")
              .font(.body)
              .foregroundStyle(.secondary)
              .frame(width: iconWidth)
              .accessibilityHidden(true)
            Text(prompt)
              .font(.body)
              .foregroundStyle(.primary)
              .multilineTextAlignment(.leading)
              .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
              .fixedSize(horizontal: false, vertical: true)
              .modifier(StarterTextReveal(line: index + 1))
            Spacer(minLength: 0)
          }
          // The bubble lines up with the project folders and the composer's +.
          .padding(.leading, 17)
          .padding(.trailing, 16)
          .padding(.vertical, 6)
          .frame(minHeight: 44)
          .openCodeTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityHint("Types it into the message")
        .accessibilityIdentifier("starter-prompt")
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("starter-prompts")
  }
}

/// The prompt and its action exist before this decorative entrance.
private struct StarterTextReveal: ViewModifier {
  let line: Int
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var revealed = false

  func body(content: Content) -> some View {
    content
      .opacity(revealed ? 1 : 0)
      .offset(y: reduced || revealed ? 0 : CGFloat(HouseMotion.distanceRise))
      .blur(radius: reduced || revealed ? 0 : CGFloat(HouseMotion.blurL))
      .task(id: reduced) {
        guard !revealed else { return }
        if !reduced {
          do {
            try await Task.sleep(for: .milliseconds(Int64(Double(line) * HouseMotion.staggerLine)))
            try Task.checkCancellation()
          } catch { return }
        }
        withAnimation(HouseMotion.easeOut(reduced ? HouseMotion.reducedDuration : HouseMotion.durationBase)) {
          revealed = true
        }
      }
  }
}
