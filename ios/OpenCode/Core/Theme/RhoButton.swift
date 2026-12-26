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

/// A message box chip: black, as every labelled action is.
struct RhoChip: ViewModifier {
  @Environment(\.buttonLook) private var look

  func body(content: Content) -> some View {
    content
      // Its own words are read on the chip's ground, not the page's.
      .environment(\.colorScheme, look == .silver ? .light : .dark)
      .padding(.horizontal, 11)
      .frame(height: 32)
      .modifier(RhoFill(shape: Capsule()))
  }
}

/// One of a few choices: bare until chosen, so a row of them is no wall of black.
struct RhoChoiceStyle: ButtonStyle {
  let isChosen: Bool

  func makeBody(configuration: Configuration) -> some View {
    let ink = configuration.isPressed ? ThemePalette.pressedSilverInk
      : isChosen ? ThemePalette.sendButtonForeground : Color.primary
    let ground = configuration.isPressed ? ThemePalette.pressedSilver
      : isChosen ? ThemePalette.chosenBackground : Color.clear
    configuration.label
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(ink)
      .tint(ink)
      .padding(.horizontal, 12)
      .frame(minHeight: 36)
      .background(ground, in: .capsule)
      .overlay { if isChosen { Capsule().strokeBorder(ThemePalette.buttonEdge, lineWidth: 1) } }
      .contentShape(.capsule)
  }
}

/// A few words to choose between.
struct RhoChoice<Value: Hashable>: View {
  let values: [Value]
  @Binding var chosen: Value
  let title: (Value) -> String

  var body: some View {
    HStack(spacing: 6) {
      ForEach(values, id: \.self) { value in
        Button {
          chosen = value
        } label: {
          Text(title(value)).lineLimit(1).frame(maxWidth: .infinity)
        }
        .buttonStyle(RhoChoiceStyle(isChosen: value == chosen))
        .frame(minHeight: 44)
        .accessibilityAddTraits(value == chosen ? [.isSelected] : [])
      }
    }
  }
}
