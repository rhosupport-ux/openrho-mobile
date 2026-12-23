import Sharing
import SwiftUI

/// What stands beside pause while a reply is read: 15 seconds back or on, the speed,
/// and how far it is. Each button is a slot of the reply's row, in that row's height.
struct ReplyPlayBarButton<Glyph: View>: View {
  let label: LocalizedStringResource
  var value = ""
  let action: () -> Void
  @ViewBuilder let glyph: Glyph

  var body: some View {
    Button(action: action) {
      Image(systemName: "square.on.square")
        .hidden()
        .accessibilityHidden(true)
        .frame(minWidth: 44)
        .overlay { glyph.fixedSize() }
        .font(.subheadline)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(.secondary)
        .rowHitTarget(top: TranscriptMetrics.flowHalf, bottom: ReplyCopyGlyph.targetBottom, leading: 0)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(label))
    .accessibilityValue(value)
  }
}

struct ReplyJumpButton: View {
  static let seconds = 15.0
  let controller: ListenController
  let isForward: Bool

  var body: some View {
    ReplyPlayBarButton(label: isForward ? "Forward 15 seconds" : "Back 15 seconds") {
      controller.move(isForward ? Self.seconds : -Self.seconds)
    } glyph: {
      Image(systemName: isForward ? "goforward.15" : "gobackward.15")
    }
    .accessibilityIdentifier(isForward ? "reply-listen-forward" : "reply-listen-back")
  }
}

struct ReplySpeedButton: View {
  let controller: ListenController
  @Shared(.listenSpeed) private var speed

  var body: some View {
    let value = "\(speed.formatted())×"
    ReplyPlayBarButton(label: "Speed", value: value) {
      controller.faster()
    } glyph: {
      Text(value).font(.footnote.weight(.semibold))
    }
    .accessibilityIdentifier("reply-listen-speed")
  }
}

/// Alone in reading `progress`, which moves with every word.
struct ReplyListenProgress: View {
  let controller: ListenController

  var body: some View {
    ProgressView(value: min(max(controller.progress, 0), 1))
      .progressViewStyle(.linear)
      .tint(.secondary)
      .padding(.horizontal, 8)
      .accessibilityLabel("Read so far")
      .accessibilityIdentifier("reply-listen-progress")
  }
}
