import SwiftUI

/// A model's thoughts, opened: quieter type than the answer, in a frame of
/// their own so a long one never pushes the answer off the screen.
struct ThoughtView: View {
  var thought: OpenCodeThought
  var copy: (String) -> Void
  @ScaledMetric(relativeTo: .subheadline) private var mostHeight: CGFloat = 320

  var body: some View {
    VStack(alignment: .leading, spacing: TranscriptMetrics.compact) {
      if thought.isSummary {
        Text("This is a summary. The model’s maker does not send the full thoughts.")
          .font(.caption)
          .foregroundStyle(ThemePalette.tertiaryText)
          .fixedSize(horizontal: false, vertical: true)
      }
      if thought.isLive, thought.text.isEmpty {
        Text("No words yet. Some models think without sharing them.")
          .font(.subheadline)
          .foregroundStyle(ThemePalette.secondaryText)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        ThoughtFrame(mostHeight: mostHeight) {
          ScrollView { words }
            // The newest words stay in view while they come, until the reader scrolls back.
            .defaultScrollAnchor(thought.isLive ? .bottom : .top, for: .initialOffset)
            .defaultScrollAnchor(thought.isLive ? .bottom : nil, for: .sizeChanges)
            .scrollBounceBehavior(.basedOnSize)
        }
      }
      if !thought.text.isEmpty {
        Button("Copy") { copy(thought.text) }
          .font(.subheadline)
          .foregroundStyle(ThemePalette.secondaryText)
          .openCodeTapTarget()
          .frame(maxWidth: .infinity, alignment: .trailing)
          .accessibilityLabel("Copy Thoughts")
          .accessibilityIdentifier("thought-copy")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("thought")
  }

  private var words: some View {
    Text(Self.styled(thought.body))
      .font(.subheadline)
      .foregroundStyle(ThemePalette.secondaryText)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// Bold and code as the model wrote them; its lines stay its lines.
  static func styled(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
  }
}

/// The newest words of a thought on its way, three lines of them, under the
/// Working line. They come and go with the thought; a tap opens all of it.
struct ThoughtPeek: View {
  var text: String
  var open: () -> Void
  @ScaledMetric(relativeTo: .subheadline) private var lines: CGFloat = 60

  var body: some View {
    Button(action: open) {
      ThoughtFrame(mostHeight: lines, showsEnd: true) {
        Text(ThoughtView.styled(text))
          .font(.subheadline)
          .foregroundStyle(ThemePalette.tertiaryText)
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .clipped()
      // The oldest line leaves softly.
      .mask {
        VStack(spacing: 0) {
          LinearGradient(colors: [.black.opacity(0.25), .black], startPoint: .top, endPoint: .bottom).frame(height: lines / 3)
          Color.black
        }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    // The words change too fast to be read out; the line's own button opens them.
    .accessibilityHidden(true)
  }
}

/// As tall as its scroll view's words, up to `mostHeight`; past that they scroll.
/// A cell measures its row with no height offered, which `frame(maxHeight:)` would pass on.
private struct ThoughtFrame: Layout {
  var mostHeight: CGFloat
  /// Its last lines instead of its first, when there are more.
  var showsEnd = false

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let child = subviews.first else { return .zero }
    let size = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    return CGSize(width: size.width, height: min(size.height, mostHeight))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    if showsEnd {
      let end = CGPoint(x: bounds.minX, y: bounds.maxY)
      subviews.first?.place(at: end, anchor: .bottomLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
    } else {
      subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
  }
}
