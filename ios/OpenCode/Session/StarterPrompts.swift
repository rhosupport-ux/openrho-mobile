// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import AppIntents
import SwiftUI

nonisolated enum StarterPromptTunables {
  static let headerGap = Tunable<CGFloat>("starterPrompts.headerGap", "Header to prompts", default: 2, in: 0...12, step: 1)
  static let listGap = Tunable<CGFloat>("starterPrompts.listGap", "Prompts to projects", default: 12, in: 0...32, step: 1)
}

extension SessionFeature.State {
  /// The first computer's ready session: one safe first job that shows the
  /// agent reading and answering, then what was ticked under "Give it hands".
  static func firstSessionStarters(hands: [String] = []) -> [String] {
    ["Look through my Downloads and tell me what can go. Change nothing yet."]
      + hands.prefix(3).map { "Help me set up \($0) in OpenRho." }
  }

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
  @State private var showsSiriTip = true

  var body: some View {
    VStack(alignment: .leading, spacing: StarterPromptTunables.headerGap.value) {
      Text("What shall we do first?")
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
              .lineLimit(dynamicTypeSize.isAccessibilitySize ? 5 : 3)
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
      // Apple's own tip: “Call OpenRho”, with Siri at your side. It shows the intent's first phrase.
      SiriTipView(intent: StartVoiceCallIntent(), isVisible: $showsSiriTip)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityIdentifier("starter-siri-tip")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("starter-prompts")
  }
}

/// Instead of the first session, until the computer has something to think with. It leaves by itself once it does.
struct OneThingLeft: View {
  let isAsking: Bool
  let onStart: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      GeometryReader { room in
        ScrollView {
          VStack(spacing: 8) {
            StartTitle("One thing left, on your computer")
            StartLead("OpenRho there asks what it should think with. Pick one, and you can talk to it from here.")
              .frame(maxWidth: 290)
          }
          .frame(maxWidth: .infinity, minHeight: room.size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
      }
      StartButton("Done, start", action: onStart)
        .disabled(isAsking)
        .frame(maxWidth: 480)
        .padding(.vertical, 20)
    }
    .padding(.horizontal, 20)
    .background(ThemePalette.canvas)
    .accessibilityIdentifier("one-thing-left")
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
