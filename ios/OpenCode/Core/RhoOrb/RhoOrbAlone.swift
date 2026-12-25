import SwiftUI

extension View {
  /// The orb without its word. Under Reduce Motion `RhoOrbAtWork` always shows
  /// one, and the words beside our orbs already say it.
  func orbAlone(size: CGFloat) -> some View {
    fixedSize().frame(width: size, height: size, alignment: .leading).clipped()
  }
}
