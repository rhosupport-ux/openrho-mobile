import SwiftUI

/// What stands between the person and a machine they reach by ssh, and the way on where there is one.
/// Android: OwnMachineViews.kt.
struct MachineAtTheDoor: View {
  let computer: TerminalsFeature.Computer
  let send: (TerminalsFeature.Action) -> Void

  private var detail: String { computer.detail ?? "" }
  private var shown: String { computer.reach == .keyNotThere ? OwnMachine.lineToPaste(detail) : detail }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(computer.reach.words ?? "")
        .foregroundStyle(computer.reach == .changedServer ? ThemePalette.stopped : ThemePalette.secondaryText)
      Text(verbatim: shown)
        .font(.footnote.monospaced())
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(ThemePalette.userBubble, in: .rect(cornerRadius: 16))
        .accessibilityIdentifier("machine-detail")
      switch computer.reach {
      case .newServer:
        Button("Trust This Computer") { send(.machineTrusted(computerID: computer.id, fingerprint: detail)) }
          .openCodePrimaryButton()
      case .keyNotThere:
        HStack(spacing: 12) {
          Button("Copy the Line") { UIPasteboard.general.string = shown }
            .openCodePrimaryButton()
          Button("Try Again") { send(.askAgainTapped(computerID: computer.id)) }
            .openCodeSecondaryButton()
        }
      default: EmptyView()
      }
    }
  }
}

/// A machine without OpenRho: what it’s called, where it is and who signs in. No password anywhere.
struct AddMachineView: View {
  let onAdd: (OwnMachine) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var address = ""
  @State private var user = ""

  private var machine: OwnMachine? { OwnMachine(name: name, address: address, user: user) }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Address", text: $address)
            .keyboardType(.URL)
            .accessibilityIdentifier("machine-address")
          TextField("User", text: $user)
            .accessibilityIdentifier("machine-user")
        } footer: {
          Text("For a computer or server without OpenRho. This iPhone signs in with a key of its own; no password is asked for or kept.")
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        Section { TextField("Name (optional)", text: $name).accessibilityIdentifier("machine-name") }
      }
      .navigationTitle("Add a Computer by ssh")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add") {
            if let machine { onAdd(machine) }
            dismiss()
          }
          .disabled(machine == nil)
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}
