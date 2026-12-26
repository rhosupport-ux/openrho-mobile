import SwiftUI

/// What the message button draws: a phone to talk, an arrow to send, a square to
/// stop. The house's one shape that changes (rhobear-design parts/message-button):
/// five bars are the arrow (the middle one is its stem, two on each side its head)
/// and the square (the middle one grows, the others go under it); for the phone
/// they shrink into the middle. The floating call lifts off this button as the same phone.
nonisolated enum MessageButtonGlyph: Equatable, CaseIterable {
  case call, send, stop

  /// In a box 24 wide.
  nonisolated struct Bar: Equatable {
    var x, y, width, height, angle: CGFloat
    var radius: CGFloat { min(width / 2, 2.5) }
  }

  var bars: [Bar] {
    switch self {
    case .call: Array(repeating: Bar(x: 12, y: 12, width: 0, height: 0, angle: 0), count: 5)
    case .send: [
        Bar(x: 8.6, y: 8.4, width: 2, height: 9.6, angle: 45), Bar(x: 8.6, y: 8.4, width: 2, height: 9.6, angle: 45),
        Bar(x: 12, y: 12, width: 2, height: 15, angle: 0),
        Bar(x: 15.4, y: 8.4, width: 2, height: 9.6, angle: -45), Bar(x: 15.4, y: 8.4, width: 2, height: 9.6, angle: -45),
      ]
    case .stop: [
        Bar(x: 10, y: 12, width: 2, height: 8, angle: 0), Bar(x: 11, y: 12, width: 2, height: 8, angle: 0),
        Bar(x: 12, y: 12, width: 12, height: 12, angle: 0),
        Bar(x: 13, y: 12, width: 2, height: 8, angle: 0), Bar(x: 14, y: 12, width: 2, height: 8, angle: 0),
      ]
    }
  }
}

struct MessageButtonBars: View {
  let glyph: MessageButtonGlyph
  let side: CGFloat

  var body: some View {
    let unit = side / 24
    ZStack {
      ForEach(Array(glyph.bars.enumerated()), id: \.offset) { _, bar in
        RoundedRectangle(cornerRadius: bar.radius * unit)
          .frame(width: bar.width * unit, height: bar.height * unit)
          .rotationEffect(.degrees(bar.angle))
          .position(x: bar.x * unit, y: bar.y * unit)
      }
      Image(systemName: "phone.fill")
        .font(.system(size: side, weight: .medium))
        .scaleEffect(glyph == .call ? 1 : 0.01)
        .opacity(glyph == .call ? 1 : 0)
    }
    .frame(width: side, height: side)
  }
}

/// The shape last drawn. Each control is its own view, so a press can't change
/// meaning under the finger; the new one starts from the shape the old one had.
@MainActor
final class MessageButtonFace {
  var glyph: MessageButtonGlyph?
  nonisolated deinit {}
}

struct MessageButtonLabel: View {
  let control: ComposerTrailingControl
  let glyph: MessageButtonGlyph
  let showsProgress: Bool
  let reducedMotion: Bool
  let visualOffsetX: CGFloat
  let face: MessageButtonFace
  @State private var shown: MessageButtonGlyph
  /// Grows with the text up to the 44 pt slot.
  @ScaledMetric(relativeTo: .body) private var scaledDiameter: CGFloat = 34

  init(
    control: ComposerTrailingControl, glyph: MessageButtonGlyph, showsProgress: Bool,
    reducedMotion: Bool, visualOffsetX: CGFloat, face: MessageButtonFace
  ) {
    self.control = control
    self.glyph = glyph
    self.showsProgress = showsProgress
    self.reducedMotion = reducedMotion
    self.visualOffsetX = visualOffsetX
    self.face = face
    _shown = State(initialValue: face.glyph ?? glyph)
  }

  private var isOff: Bool { control == .send(enabled: false) }

  var body: some View {
    let diameter = min(scaledDiameter * (ComposerTunables.buttonDiameter.value / 34), 44)
    ZStack {
      if showsProgress {
        ProgressView().controlSize(.small).tint(control.foreground).transition(.opacity)
      } else {
        // Reduce Motion: one shape fades into the next, nothing travels.
        MessageButtonBars(glyph: shown, side: diameter / 2)
          .id(reducedMotion ? shown : .call)
          .transition(.opacity)
      }
    }
    .animation(HouseMotion.easeInout(HouseMotion.reducedDuration), value: showsProgress)
    .foregroundStyle(control.foreground)
    .frame(width: diameter, height: diameter)
    .background(control.background, in: .circle)
    .overlay { if control != .mic { Circle().strokeBorder(ThemePalette.buttonEdge, lineWidth: 1) } }
    // The disc and its shape dim as one.
    .compositingGroup()
    .opacity(isOff ? ComposerTunables.emptySendOpacity.value : 1)
    .animation(Motion.swap.animation(isOff ? .exit : .enter, reduceMotion: reducedMotion), value: isOff)
    .offset(x: visualOffsetX)
    .openCodeTapTarget(accessibility: false)
    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    .accessibilityElement(children: .ignore)
    .onChange(of: glyph, initial: true) { _, next in
      face.glyph = next
      guard shown != next else { return }
      withAnimation(reducedMotion ? HouseMotion.easeInout(HouseMotion.reducedDuration) : HouseMotion.springSoft) { shown = next }
    }
  }
}
