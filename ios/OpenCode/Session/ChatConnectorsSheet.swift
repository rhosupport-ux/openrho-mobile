import ComposableArchitecture
import SwiftUI

/// The Chat side's + menu, Connectors: one row per connector with its switch, what it does and
/// what it adds. A connector that is not connected says so and has no switch: it is connected on
/// the computer.
struct ChatConnectorsSheet: View {
  let store: StoreOf<SessionFeature>
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        if let failed = store.chatConnectors.failed {
          Text("Couldn’t turn on \(failed). The message waits.")
            .font(.subheadline)
            .foregroundStyle(.red)
        }
        if let shown = store.chatConnectorsShown {
          if shown.connectors.isEmpty {
            Text("This computer offers no connectors.")
              .foregroundStyle(.secondary)
          } else {
            ForEach(shown.connectors) { connector in
              row(connector)
            }
            Text(
              costOf(shown) > 0
                ? "What is on adds a little to every answer: about \(about(costOf(shown)).formatted()) tokens."
                : "All off. Turn on what this chat needs. Each one adds a little to every answer."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
          }
        } else {
          ProgressView()
            .frame(maxWidth: .infinity)
        }
      }
      .navigationTitle("Connectors")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  @ViewBuilder
  private func row(_ connector: ChatConnector) -> some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(connector.name)
        if let does = connector.does, !does.isEmpty {
          Text(does).font(.footnote).foregroundStyle(.secondary)
        }
        if connector.connected {
          Text("Reads a little more: \(about(connector.tokens).formatted()) tokens")
            .font(.footnote)
            .foregroundStyle(.secondary)
        } else {
          Text("Not connected").font(.footnote).foregroundStyle(.secondary)
          Text("Connect it on your computer.").font(.footnote).foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
      if connector.connected {
        Toggle(
          "",
          isOn: Binding(
            get: { connector.on },
            set: { store.send(.chatConnectorToggled(server: connector.server, on: $0)) }
          )
        )
        .labelsHidden()
      }
    }
    .contentShape(.rect)
  }
}
