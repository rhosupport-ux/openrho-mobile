import SwiftUI

nonisolated enum GlassGeometry {
  /// Interactive glass's pressed outline does not clamp oversized radii like
  /// a resting RoundedRectangle path does. Pass it a radius that already fits.
  static func radius(_ radius: CGFloat, height: CGFloat) -> CGFloat {
    min(max(0, radius), max(0, height) / 2)
  }
}

extension View {
  /// Liquid Glass, optionally tinted or interactive.
  func openCodeGlass<S: Shape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
    let glass = tint.map { Glass.regular.tint($0) } ?? .regular
    return glassEffect(interactive ? glass.interactive() : glass, in: shape)
  }

  /// Native prominent glass. Keeping this here prevents custom blue rectangles
  /// from drifting away from the platform's interaction and accessibility states.
  /// `ownTint`: the caller tints it and colours its letters itself.
  func openCodePrimaryButton(ownTint: Bool = false) -> some View {
    modifier(AccentLabel(isOff: ownTint))
      .buttonStyle(.glassProminent)
      .controlSize(.large)
  }

  /// Letters that can be read on a button filled with the theme's accent: the
  /// system draws them white, and the house accent is silver at night.
  func openCodeAccentLabel() -> some View { modifier(AccentLabel()) }

  /// Neutral companion to the primary action.
  func openCodeSecondaryButton() -> some View {
    buttonStyle(.glass)
      .controlSize(.large)
  }
}

private struct AccentLabel: ViewModifier {
  var isOff = false
  @Environment(\.isEnabled) private var isEnabled

  func body(content: Content) -> some View {
    if isOff || !isEnabled { content } else { content.foregroundStyle(ThemePalette.onAccent) }
  }
}
