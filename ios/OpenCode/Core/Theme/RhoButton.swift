import SwiftUI

/// Every button and chip: black, a white label, a thin silver edge, by day and after dark; silver
/// grey only under the finger. A person may pick silver instead (Settings › Appearance).
struct RhoFill<S: InsettableShape>: ViewModifier {
  let shape: S
  var isPressed = false

  func body(content: Content) -> some View {
    let ink = isPressed ? ThemePalette.pressedSilverInk : ThemePalette.sendButtonForeground
    content
      .foregroundStyle(ink)
      .tint(ink)
      .background { shape.fill(isPressed ? ThemePalette.pressedSilver : ThemePalette.sendButtonBackground) }
      .overlay { shape.strokeBorder(ThemePalette.buttonEdge, lineWidth: 1) }
  }
}

/// A labelled button in that look; `controlSize(.large)` is the page's main one.
struct RhoButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.controlSize) private var controlSize

  func makeBody(configuration: Configuration) -> some View {
    let large = controlSize == .large
    configuration.label
      .font(large ? .headline : .subheadline.weight(.semibold))
      .padding(.horizontal, large ? 20 : 14)
      .frame(minHeight: large ? 50 : 34)
      .modifier(RhoFill(shape: Capsule(), isPressed: configuration.isPressed))
      .contentShape(.capsule)
      .opacity(isEnabled ? 1 : 0.45)
      .motionPressEffect(configuration.isPressed)
  }
}

/// A few words to choose between, as chips; the chosen one carries a tick and a brighter edge.
struct RhoChoice<Value: Hashable>: View {
  let values: [Value]
  @Binding var chosen: Value
  let title: (Value) -> String

  var body: some View {
    HStack(spacing: 8) {
      ForEach(values, id: \.self) { value in
        Button {
          chosen = value
        } label: {
          HStack(spacing: 5) {
            if value == chosen { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
            Text(title(value)).lineLimit(1)
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(RhoButtonStyle())
        .overlay { if value == chosen { Capsule().strokeBorder(ThemePalette.buttonEdge, lineWidth: 2.5).allowsHitTesting(false) } }
        .frame(minHeight: 44)
        .accessibilityAddTraits(value == chosen ? [.isSelected] : [])
      }
    }
  }
}
