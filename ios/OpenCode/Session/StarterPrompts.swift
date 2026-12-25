// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import AppIntents
import SwiftUI

nonisolated enum StarterPromptTunables {
  static let headerGap = Tunable<CGFloat>("starterPrompts.headerGap", "Header to prompts", default: 20, in: 0...40, step: 1)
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

/// The house orb over a new session's projects, waiting for the first words.
/// Composing, it goes; a short window has no room for it.
struct EmptySessionOrb: View {
  @Environment(\.verticalSizeClass) private var verticalSizeClass

  var body: some View {
    if verticalSizeClass != .compact {
      RhoOrbAtWork(.waiting, size: 72, showsWord: false, ink: ThemePalette.text, ball: ThemePalette.accent)
        .orbAlone(size: 72)
        .padding(.bottom, 24)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
  }
}

/// The start's own moment: the question, and the first jobs as cards, in the
/// place of a draft's recent projects. A tap types the prompt into the
/// composer for the person to send; composing, they fade away.
struct StarterPromptList: View {
  var prompts: [String]
  var onPick: (String) -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var showsSiriTip = true

  var body: some View {
    VStack(spacing: 0) {
      StartTitle("What shall we do first?")
        .modifier(StarterTextReveal(line: 0))
        .padding(.bottom, StarterPromptTunables.headerGap.value)
      VStack(spacing: 8) {
        ForEach(Array(prompts.enumerated()), id: \.element) { index, prompt in
          StartCard(padding: 0, action: { onPick(prompt) }) {
            HStack(spacing: 12) {
              Text(prompt)
                .font(.callout.weight(index == 0 ? .semibold : .medium))
                .foregroundStyle(ThemePalette.text)
                .multilineTextAlignment(.leading)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 6 : 4)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(StarterTextReveal(line: index + 1))
              Spacer(minLength: 0)
              Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ThemePalette.secondaryText)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: index == 0 ? 72 : 52)
          }
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityHint("Types it into the message")
          .accessibilityIdentifier("starter-prompt")
        }
      }
      .frame(maxWidth: 480)
      // Apple's own tip: “Call OpenRho”, with Siri at your side. It shows the intent's first phrase.
      SiriTipView(intent: StartVoiceCallIntent(), isVisible: $showsSiriTip)
        .frame(maxWidth: 480)
        .padding(.top, 12)
        .accessibilityIdentifier("starter-siri-tip")
    }
    .padding(.horizontal, 16)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("starter-prompts")
  }
}

/// Instead of the first session, until the computer has something to think with. It leaves by itself once it does.
struct OneThingLeft: View {
  let isAsking: Bool
  let onStart: () -> Void
  let onAddKey: () -> Void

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
      VStack(spacing: 10) {
        StartButton("Done, start", action: onStart)
          .disabled(isAsking)
        StartButton("Add a Key", isPrimary: false, action: onAddKey)
          .accessibilityIdentifier("one-thing-add-key")
      }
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
