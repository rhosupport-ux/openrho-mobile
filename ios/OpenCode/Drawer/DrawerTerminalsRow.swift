import ComposableArchitecture
import SwiftUI

/// One tap to the person's own terminals on their computers.
struct DrawerTerminalsRow: View {
  let hasComputers: Bool
  @Shared(.terminalsDoor) private var door

  var body: some View {
    if hasComputers {
      Button { $door.withLock { $0 = TerminalsDoor() } } label: {
        Label("Terminals", systemImage: "terminal")
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .padding(.horizontal, DrawerMetrics.textInset)
      .accessibilityIdentifier("drawer-terminals")
    }
  }
}
