import ComposableArchitecture
import SwiftUI

/// Settings › Connectors: the computer's MCP servers, each with its state in
/// words and a switch. Nothing is added or removed here.
struct ConnectorsView: View {
  @State private var store: StoreOf<ServerCapabilitiesFeature>
  @State private var reasonFor: OpenCodeMCPServer?

  init(server: OpenCodeServer) {
    _store = State(initialValue: Store(initialState: ServerCapabilitiesFeature.State(server: server, page: .connectors)) {
      ServerCapabilitiesFeature()
    })
  }

  var body: some View {
    List {
      content
    }
    .overlay { stateView }
    .listSectionSpacing(.compact)
    .navigationTitle("Connectors")
    .screenName("Settings › Connectors")
    .navigationBarTitleDisplayMode(.inline)
    .task { store.send(.task) }
    .onDisappear { store.send(.disappeared) }
    .refreshable { await store.send(.refreshPulled).finish() }
    .capabilitiesCodeAlert(store)
    .capabilitiesDoor(store)
    .capabilitiesReturnRefresh(store)
    .alert(reasonTitle, isPresented: reasonShown, presenting: reasonFor) { mcp in
      Button("Try Again") { store.send(.connectTapped(mcp.name)) }
      Button("OK", role: .cancel) {}
    } message: { mcp in
      Text(mcp.connectorReason ?? "The computer didn’t say why.")
    }
    .alert(allowTitle, isPresented: allowShown, presenting: store.allowing) { name in
      Button("Allow") { store.send(.allowConfirmed(name: name)) }
      Button("Cancel", role: .cancel) {}
    } message: { name in
      Text("It will use \(ServerBrand.mcp(name).name) without asking you, on your computer too.")
    }
    .accessibilityIdentifier("settings-connectors")
  }

  private var allowTitle: String {
    "Allow \(store.allowing.map { ServerBrand.mcp($0).name } ?? "It")?"
  }

  private var allowShown: Binding<Bool> {
    Binding(get: { store.allowing != nil }, set: { if !$0 { store.send(.allowCancelled) } })
  }

  private var reasonTitle: String {
    guard let reasonFor else { return "Couldn’t Connect" }
    return "Couldn’t Connect \(ServerBrand.mcp(reasonFor.name).name)"
  }

  private var reasonShown: Binding<Bool> {
    Binding(get: { reasonFor != nil }, set: { if !$0 { reasonFor = nil } })
  }

  @ViewBuilder
  private var content: some View {
    if store.needsDoor {
      Section {
        Button { store.send(.doorTapped) } label: {
          Label(KeyDoorWords.letIn, systemImage: "key.fill")
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("connectors-door")
      } footer: {
        Text(KeyDoorWords.unknownPhoneDescription(store.server.friendlyName))
      }
    } else if store.capabilities != nil {
      let servers = store.mcpServers
      if servers.isEmpty {
        Section {
          Text("No connectors on \(store.server.friendlyName) yet. Add them there in OpenRho.")
            .foregroundStyle(.secondary)
        } footer: {
          if let error = store.mcpError {
            Text(error).foregroundStyle(.red)
          } else if let problem = store.loadProblem {
            Text(problem.sentence).foregroundStyle(.red)
            Button("Try Again") { store.send(.refreshPulled) }
          }
        }
      } else {
        Section {
          ForEach(servers) { mcp in
            ConnectorRow(
              mcp: mcp,
              computer: store.server.friendlyName,
              isChanging: store.changingMCP.contains(mcp.name),
              signInOption: store.state.signInOption(mcp),
              onToggle: { store.send(.connectorToggled(name: mcp.name, on: $0)) },
              onChoose: { store.send(.connectorChosen(name: mcp.name, may: $0)) },
              onSignIn: { store.send(.signInTapped(mcp.name)) },
              onTryAgain: { store.send(.connectTapped(mcp.name)) },
              onShowReason: { reasonFor = mcp }
            )
          }
        } footer: {
          if let error = store.mcpError {
            Text(error).foregroundStyle(.red)
          } else if let problem = store.loadProblem {
            Text(problem.sentence).foregroundStyle(.red)
            Button("Try Again") { store.send(.refreshPulled) }
          } else if servers.contains(where: { $0.may != nil && $0.status != .disabled }) {
            Text("Ask: agents ask every time before they use it. Allowed: they ask only before they send or delete. Never: no agent uses it. Reads, until you choose: agents read with it and ask before they change something.")
          }
        }
      }
    }
  }

  @ViewBuilder
  private var stateView: some View {
    if store.needsDoor {
      EmptyView()
    } else if store.capabilities == nil {
      if let problem = store.loadProblem {
        switch problem {
        case let .unreachable(name):
          ContentUnavailableView {
            Label("Couldn’t Reach \(name)", systemImage: "wifi.exclamationmark")
          } description: {
            Text("Check that it’s on and OpenRho is open.")
          } actions: {
            Button("Try Again") { store.send(.refreshPulled) }
              .openCodeSecondaryButton()
          }
        case .tooOld:
          ContentUnavailableView {
            Label("Update OpenRho on \(store.server.friendlyName)", systemImage: "desktopcomputer")
          } description: {
            Text("Its version doesn’t have this list yet.")
          } actions: {
            Button("Try Again") { store.send(.refreshPulled) }
              .openCodeSecondaryButton()
          }
        case let .other(message):
          ContentUnavailableView {
            Label("Couldn’t Load Connectors", systemImage: "exclamationmark.triangle")
          } description: {
            Text(message)
          } actions: {
            Button("Try Again") { store.send(.refreshPulled) }
              .openCodeSecondaryButton()
          }
        }
      } else if let error = store.error {
        ContentUnavailableView {
          Label("Couldn’t Load Connectors", systemImage: "exclamationmark.triangle")
        } description: {
          Text(error)
        } actions: {
          Button("Try Again") { store.send(.refreshPulled) }
            .openCodeSecondaryButton()
        }
      } else {
        ProgressView("Loading Connectors")
      }
    }
  }
}

private struct ConnectorRow: View {
  let mcp: OpenCodeMCPServer
  let computer: String
  let isChanging: Bool
  let signInOption: ServerCapabilitiesFeature.SignInOption?
  let onToggle: (Bool) -> Void
  let onChoose: (OpenCodeMCPServer.May) -> Void
  let onSignIn: () -> Void
  let onTryAgain: () -> Void
  let onShowReason: () -> Void

  private var displayName: String { ServerBrand.mcp(mcp.name).name }

  private var canToggle: Bool {
    switch mcp.status {
    case .connected, .disabled, .unknown: true
    default: false
    }
  }

  private var showsReason: Bool {
    switch mcp.status {
    case .failed, .unknown: mcp.connectorReason != nil
    default: false
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(displayName)
          statusLine
        }
        Spacer(minLength: 0)
        Toggle("", isOn: Binding(get: { mcp.status.connectorSwitchOn }, set: onToggle))
          .labelsHidden()
          .disabled(!canToggle || isChanging)
          .accessibilityLabel(displayName)
          .accessibilityValue(mcp.status.connectorWords)
          .accessibilityIdentifier("connectors-switch-\(mcp.name)")
      }
      choice
      actions
    }
    .padding(.vertical, 2)
  }

  @ViewBuilder
  private var statusLine: some View {
    HStack(spacing: 6) {
      if isChanging {
        ProgressView().controlSize(.mini)
      }
      if showsReason {
        Button(action: onShowReason) {
          HStack(spacing: 2) {
            Text(mcp.status.connectorWords)
            Image(systemName: "info.circle")
              .font(.caption)
          }
          .font(.subheadline)
          .foregroundStyle(mcp.status.tint)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityHint("Shows why it couldn’t connect.")
        .accessibilityIdentifier("connectors-reason-\(mcp.name)")
      } else {
        Text(mcp.status.connectorWords)
          .font(.subheadline)
          .foregroundStyle(mcp.status.tint)
      }
    }
  }

  /// What agents may do with it, on a computer that offers the choice and while it is on.
  @ViewBuilder
  private var choice: some View {
    if let may = mcp.may, mcp.status != .disabled {
      Picker("Agents may use it", selection: Binding(get: { may }, set: onChoose)) {
        ForEach(OpenCodeMCPServer.May.allCases.filter { $0 != .reads || may == .reads }, id: \.self) { Text($0.words).tag($0) }
      }
      .font(.subheadline)
      .disabled(isChanging)
      .frame(minHeight: 44)
      .accessibilityLabel("What agents may do with \(displayName)")
      .accessibilityIdentifier("connectors-may-\(mcp.name)")
    }
  }

  @ViewBuilder
  private var actions: some View {
    switch mcp.status {
    case .needsAuth:
      switch signInOption {
      case .button:
        Button("Sign In", action: onSignIn)
          .buttonStyle(CapsuleActionStyle(kind: .prominent))
          .disabled(isChanging)
          .accessibilityIdentifier("connectors-sign-in-\(mcp.name)")
      case .signInOnComputer:
        Text("Sign in on \(computer)")
          .font(.footnote)
          .foregroundStyle(.secondary)
      case .changeAtComputer:
        Text("Change this at \(computer)")
          .font(.footnote)
          .foregroundStyle(.secondary)
      case nil:
        EmptyView()
      }
    case .failed, .unknown:
      Button("Try Again", action: onTryAgain)
        .buttonStyle(CapsuleActionStyle(kind: .inverse))
        .disabled(isChanging)
        .accessibilityIdentifier("connectors-try-again-\(mcp.name)")
    default:
      EmptyView()
    }
  }
}
