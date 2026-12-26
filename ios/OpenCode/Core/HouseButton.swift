import ComposableArchitecture
import SwiftUI

/// The house's black and silver, the same by day and by night.
nonisolated enum HouseInk {
  static let black = Color(red: 11 / 255, green: 11 / 255, blue: 15 / 255)
  static let silver = Color(red: 198 / 255, green: 200 / 255, blue: 205 / 255)
}

/// Every button and chip: black, a white label, a thin silver edge. Silver only under the finger
/// or pointer, or for a person who picked Silver in Settings. A chosen chip wears the wider edge.
struct HouseButtonStyle<Face: InsettableShape>: ButtonStyle {
  let shape: Face
  var isChosen = false
  /// False for a tab that is not the one here: it shows its label bare.
  var isFilled = true

  func makeBody(configuration: Configuration) -> some View {
    HouseFace(shape: shape, isChosen: isChosen, isFilled: isFilled, isPressed: configuration.isPressed, label: configuration.label)
  }
}

private struct HouseFace<Face: InsettableShape, Label: View>: View {
  let shape: Face
  let isChosen: Bool
  let isFilled: Bool
  let isPressed: Bool
  let label: Label
  @Shared(.appStorage("appearance-button-look")) private var look = "black"
  @State private var isUnderPointer = false

  var body: some View {
    let isSilver = isPressed || isUnderPointer || look == "silver"
    Group {
      if isFilled {
        label
          .foregroundStyle(isSilver ? HouseInk.black : Color.white)
          .background(isSilver ? HouseInk.silver : HouseInk.black, in: shape)
          .overlay(shape.strokeBorder(HouseInk.silver.opacity(isChosen ? 1 : 0.6), lineWidth: isChosen ? 2.5 : 1))
      } else {
        label.foregroundStyle(ThemePalette.secondaryText)
      }
    }
    .contentShape(shape)
    .onHover { isUnderPointer = $0 }
  }
}
