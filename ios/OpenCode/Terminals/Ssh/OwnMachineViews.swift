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
      if !detail.isEmpty {
        Text(verbatim: shown)
          .font(.footnote.monospaced())
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(16)
          .background(ThemePalette.userBubble, in: .rect(cornerRadius: 16))
          .accessibilityIdentifier("machine-detail")
      }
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
      case .notLetIn, .tooManyKeys, .serverTooOld:
        Button("Try Again") { send(.askAgainTapped(computerID: computer.id)) }
          .openCodeSecondaryButton()
      default: EmptyView()
      }
    }
  }
}

/// A machine without OpenRho: what it’s called, where it is and who signs in. No password anywhere.
struct AddMachineView: View {
  let onAdd: (OwnMachine, BroughtKey?) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var address = ""
  @State private var user = ""

  /// Nil: this iPhone's own key.
  @State private var key: String?

  private var machine: OwnMachine? { refused == nil ? OwnMachine(name: name, address: address, user: user) : nil }

  private var refused: GivenKey.Refused? {
    guard let key else { return nil }
    do throws(GivenKey.Refused) { _ = try GivenKey.read(key) } catch { return error }
    return nil
  }

  private var keyWords: String {
    switch key?.isEmpty == false ? refused : nil {
    case .unreadable: "This isn’t a private key OpenRho can read. Paste all of it, from the first line to the last."
    case .hasPassphrase: "This key has a passphrase, and OpenRho never keeps one. Use this iPhone’s own key instead."
    case .isRSA: "RSA keys don’t work here. Use an Ed25519 or ECDSA key, or this iPhone’s own."
    case nil: "Paste the whole private key. It stays on this iPhone, in its keychain, and goes when you remove the computer."
    }
  }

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
        if key == nil {
          Section { Button("Use a Key I Have") { key = "" } }
        } else {
          Section {
            TextField("Private Key", text: Binding { key ?? "" } set: { key = $0 }, axis: .vertical)
              .font(.footnote.monospaced())
              .lineLimit(1...6)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .accessibilityIdentifier("machine-key")
            Button("Use This iPhone’s Key") { key = nil }
          } footer: {
            Text(keyWords)
          }
        }
      }
      .navigationTitle("Add a Computer by ssh")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add") {
            if let machine { onAdd(machine, key.map(BroughtKey.init)) }
            dismiss()
          }
          .disabled(machine == nil)
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}
