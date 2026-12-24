import ComposableArchitecture
import PhoneConnectors
import SwiftUI

/// Settings › Models on this iPhone › Connectors: what the phone’s own models may use, and which tools are on.
struct PhoneConnectorsView: View {
  @State private var storeSlot = MadeOnce<StoreOf<PhoneConnectorsFeature>>()

  private var store: StoreOf<PhoneConnectorsFeature> {
    storeSlot.make { Store(initialState: PhoneConnectorsFeature.State()) { PhoneConnectorsFeature() } }
  }

  var body: some View {
    List {
      intro
      if let problem = store.problem {
        Section {
          Label(problem, systemImage: "exclamationmark.circle")
            .font(.subheadline)
            .accessibilityIdentifier("connectors-problem")
        }
      }
      if !store.hasOurs { ours }
      ForEach(store.cards) { card in
        ConnectorSection(card: card, isWorking: store.working == card.id, isLocked: store.working != nil) { store.send($0) }
      }
      another
    }
    .listSectionSpacing(.compact)
    .navigationTitle("Connectors")
    .navigationBarTitleDisplayMode(.inline)
    .screenName("Settings › Models on this iPhone › Connectors")
    .task { store.send(.task) }
    .onDisappear { store.send(.disappeared) }
    .alert(
      "Remove This Connector?",
      isPresented: Binding(get: { store.confirmingRemove != nil }, set: { if !$0 { store.send(.removeCancelled) } }),
      presenting: store.confirmingRemove
    ) { _ in
      Button("Remove", role: .destructive) { store.send(.removeConfirmed) }
      Button("Keep It", role: .cancel) { store.send(.removeCancelled) }
    } message: { card in
      Text("The models on this iPhone can no longer use \(card.name), and you are signed out of it here.")
    }
  }

  private var intro: some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        Text("The iPhone talks to a connector directly. What a model writes to it leaves the iPhone; each time, it asks you first.")
        if !store.hasModel {
          Text("No model here can use one yet. The ones that can say so on the page before this.")
            .accessibilityIdentifier("connectors-no-model")
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 10, trailing: 20))
    }
  }

  private var ours: some View {
    Section {
      Button { store.send(.oursTapped) } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text("Connect RHOBEAR")
            .font(.body.weight(.semibold))
          Text("Our own tools. You sign in once.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
      }
      .disabled(store.working != nil)
      .accessibilityIdentifier("connectors-ours")
    } footer: {
      Text("Some of its tools use your RHOBEAR credit.")
    }
  }

  private var another: some View {
    Section {
      TextField("https://example.com/mcp", text: Binding(get: { store.address }, set: { store.send(.addressChanged($0)) }))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(.URL)
        .submitLabel(.go)
        .onSubmit { store.send(.addTapped) }
        .accessibilityLabel("Connector address")
        .accessibilityIdentifier("connectors-address")
      if store.showsKey {
        SecureField("Key", text: Binding(get: { store.key }, set: { store.send(.keyChanged($0)) }))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .accessibilityIdentifier("connectors-key")
      } else {
        Button("I Have a Key for It") { store.send(.keyShown) }
          .font(.subheadline)
      }
      HStack(spacing: 8) {
        Button("Connect") { store.send(.addTapped) }
          .font(.body.weight(.semibold))
          .disabled(!store.canAdd)
          .accessibilityIdentifier("connectors-add")
        if store.working == PhoneConnectorsFeature.State.adding {
          Spacer(minLength: 8)
          ProgressView()
        }
      }
    } header: {
      Text("Another One, by Its Address")
    } footer: {
      Text("Any MCP server works. If it wants a sign-in, its page opens. A key stays in this iPhone’s Keychain.")
    }
  }
}

/// One connector: its address, its tools with a switch each, and the two things to do with it.
private struct ConnectorSection: View {
  let card: PhoneConnectorCard
  let isWorking: Bool
  let isLocked: Bool
  let send: (PhoneConnectorsFeature.Action) -> Void
  @State private var showsTools = false

  var body: some View {
    Section {
      DisclosureGroup(isExpanded: $showsTools) {
        ForEach(card.tools) { tool in
          Toggle(isOn: Binding(get: { card.on.contains(tool.name) }, set: { send(.toolTapped(id: card.id, tool: tool.name, on: $0)) })) {
            VStack(alignment: .leading, spacing: 2) {
              Text(tool.name)
              Text(tool.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
          }
          .disabled(isLocked)
        }
      } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text(card.on.isEmpty ? "Pick its tools" : "\(card.on.count) of \(card.tools.count) tools on")
          Text(card.address.host ?? card.address.absoluteString)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      .accessibilityIdentifier("connectors-tools-\(card.id)")
      HStack(spacing: 8) {
        Button("Check Again") { send(.renewTapped(card.id)) }
          .openCodeTapTarget(accessibility: false)
        if isWorking { ProgressView() }
        Spacer(minLength: 8)
        Button("Remove", role: .destructive) { send(.removeTapped(card.id)) }
          .openCodeTapTarget(accessibility: false)
      }
      .buttonStyle(.borderless)
      .disabled(isLocked)
    } header: {
      Text(card.name)
    } footer: {
      if card.on.isEmpty { Text("A model on a phone keeps up to \(PhoneConnectorBook.mostTools) tools apart. Turn on the ones you need.") }
    }
  }
}
