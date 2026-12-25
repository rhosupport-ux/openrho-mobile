import SwiftUI

/// One tap to the person's own terminals on their computers.
struct DrawerTerminalsRow: View {
  let current: OpenCodeServer
  let computers: [OpenCodeServer]
  @State private var isOpen = false

  var body: some View {
    if !computers.isEmpty {
      Button { isOpen = true } label: {
        Label("Terminals", systemImage: "terminal")
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .padding(.horizontal, DrawerMetrics.textInset)
      .accessibilityIdentifier("drawer-terminals")
      .fullScreenCover(isPresented: $isOpen) {
        TerminalsView(current: current, saved: computers) { isOpen = false }
      }
    }
  }
}
