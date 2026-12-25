import ComposableArchitecture
import SwiftUI
import UIKit

/// What an agent chose to show, in place of its session's transcript: the
/// words, then pictures, films and recordings as the transcript shows them.
/// Its own answers stand over the composer, always in sight; the person's
/// words go through the composer, microphone and all. Either answer is an
/// ordinary message to the session.
struct ForYouCardView: View {
  let store: StoreOf<SessionFeature>
  let card: ForYouCard
  let top: CGFloat
  /// Not while the person types: the keyboard has the answers' place.
  let showsChoices: Bool
  let onPreviewImage: (TranscriptImagePreview) -> Void
  let onOpenFile: (AgentFileReference) -> Void
  @State private var blocks: [OpenCodeMarkdownBlock] = []

  /// The session's state, drawn as everywhere else. A card that asks waits for its person whatever the run says.
  private var state: AgentState? {
    AgentState(
      waitsForYou: card.asks, isRunning: store.isRunning, reported: store.session?.reported, pushed: nil, speaks: false
    )
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        if let state { AgentStateLabel(state: state) }
        Text(card.title)
          .font(.title2.weight(.bold))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        MarkdownBlocksView(
          blocks: blocks,
          server: store.server,
          directory: store.session?.directory,
          onPreviewImage: onPreviewImage,
          onOpenFile: onOpenFile
        )
        .environment(\.markdownImageMaxHeight, card.choices.isEmpty ? 360 : 220)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, TranscriptMetrics.contentGutter)
      .padding(.top, top)
      .padding(.bottom, 16)
      .frame(maxWidth: TranscriptMetrics.readableColumnWidth)
      .frame(maxWidth: .infinity)
      .background { ForYouImageViewport() }
    }
    .onScrollGeometryChange(for: CGRect.self, of: { $0.visibleRect }) { _, _ in
      AgentImageVisibility.shared.setNeedsUpdate()
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if showsChoices, !card.choices.isEmpty { choices }
    }
    .background(Color(.systemBackground))
    .accessibilityIdentifier("for-you-card")
    // The card is this session's first content, as the transcript's first
    // rows would be.
    .onAppear { store.send(.firstContentFrameRendered) }
    .task(id: card) { blocks = OpenCodeMarkdownBlock.blocks(from: card.markdown) }
  }

  private var choices: some View {
    let answered = store.answeredForYouID == card.id
    return VStack(spacing: 8) {
      ForEach(Array(card.choices.enumerated()), id: \.offset) { index, choice in
        ForYouChoiceButton(choice: choice, isRecommended: index == 0) {
          store.send(.forYouChoiceTapped(choice))
        }
      }
    }
    .disabled(answered)
    .frame(maxWidth: TranscriptMetrics.readableColumnWidth)
    .padding(.horizontal, 12)
    .padding(.top, 12)
    .padding(.bottom, 16)
    .frame(maxWidth: .infinity)
    .background(Color(.systemBackground))
  }
}

private struct ForYouChoiceButton: View {
  let choice: ForYouCard.Choice
  /// The first one is the agent's own pick.
  let isRecommended: Bool
  let action: () -> Void
  @Environment(\.isEnabled) private var isEnabled
  @State private var isPicked = false

  private var leads: Bool { isEnabled ? isRecommended : isPicked }

  var body: some View {
    Button {
      isPicked = true
      action()
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 12) {
          Text(choice.label)
            .font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
          if isRecommended, isEnabled {
            Text("Recommended")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.tint)
          }
        }
        if let detail = choice.detail {
          Text(detail)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
      }
      .multilineTextAlignment(.leading)
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
      .contentShape(.rect(cornerRadius: 18))
      .overlay {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
          .strokeBorder(leads ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.separator)), lineWidth: leads ? 2 : 1)
      }
    }
    .buttonStyle(.plain)
    .opacity(isEnabled || isPicked ? 1 : 0.4)
    .accessibilityIdentifier("for-you-choice")
  }
}

/// Tells `AgentImageVisibility` what part of the card the reader sees: its
/// pictures are read as they come on screen, as the transcript's are.
private struct ForYouImageViewport: UIViewRepresentable {
  func makeUIView(context: Context) -> ForYouImageViewportView { ForYouImageViewportView() }
  func updateUIView(_ view: ForYouImageViewportView, context: Context) {}
  static func dismantleUIView(_ view: ForYouImageViewportView, coordinator: ()) {
    AgentImageVisibility.shared.unregister(view)
  }
}

private final class ForYouImageViewportView: UIView, AgentImageViewport {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  private var scrollView: UIScrollView? {
    sequence(first: self as UIView, next: \.superview).lazy.compactMap { $0 as? UIScrollView }.first
  }

  var imageViewportView: UIView { scrollView ?? self }
  var imageViewportVisibleRect: CGRect {
    guard let scrollView else { return .zero }
    return scrollView.bounds.inset(by: scrollView.adjustedContentInset)
  }
  var imageViewportIsSettling: Bool { false }
  func imageContentRevised(in view: UIView) {}

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil { AgentImageVisibility.shared.unregister(self) } else { AgentImageVisibility.shared.register(self) }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    AgentImageVisibility.shared.setNeedsUpdate()
  }
}
