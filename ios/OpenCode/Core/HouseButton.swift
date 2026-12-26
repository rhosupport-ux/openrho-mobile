import ComposableArchitecture
import SwiftUI

/// The house's black and silver.
nonisolated enum HouseInk {
  static let black = Color(red: 11 / 255, green: 11 / 255, blue: 15 / 255)
  static let silver = Color(red: 198 / 255, green: 200 / 255, blue: 205 / 255)
  /// A shade up after dark, so black still stands off a black page.
  static func ground(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(white: 0.12) : black }
}

/// A labelled action, or the chosen one of a set: black, a white label, a thin silver edge. Silver
/// only under the finger or pointer, or for a person who picked Silver in Settings. Tabs, chips and
/// cards nobody chose stay bare or light.
struct HouseButtonStyle<Face: InsettableShape>: ButtonStyle {
  let shape: Face
  var isChosen = false
  /// False for a tab or chip that is not the one here: it shows its label bare.
  var isFilled = true
  /// A thin line round a bare one.
  var isOutlined = false

  func makeBody(configuration: Configuration) -> some View {
    HouseFace(
      shape: shape, isChosen: isChosen, isFilled: isFilled, isOutlined: isOutlined,
      isPressed: configuration.isPressed, label: configuration.label
    )
  }
}

private struct HouseFace<Face: InsettableShape, Label: View>: View {
  let shape: Face
  let isChosen: Bool
  let isFilled: Bool
  let isOutlined: Bool
  let isPressed: Bool
  let label: Label
  @Shared(.appStorage("appearance-button-look")) private var look = "black"
  @State private var isUnderPointer = false
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let isSilver = isPressed || isUnderPointer || look == "silver"
    Group {
      if isFilled {
        label
          .foregroundStyle(isSilver ? HouseInk.black : Color.white)
          .background(isSilver ? HouseInk.silver : HouseInk.ground(colorScheme), in: shape)
          .overlay(shape.strokeBorder(HouseInk.silver.opacity(isChosen ? 1 : 0.6), lineWidth: isChosen ? 2.5 : 1))
      } else {
        label
          .foregroundStyle(ThemePalette.secondaryText)
          .overlay { if isOutlined { shape.strokeBorder(ThemePalette.border, lineWidth: 0.5) } }
      }
    }
    .contentShape(shape)
    .onHover { isUnderPointer = $0 }
  }
}
