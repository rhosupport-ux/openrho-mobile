import ComposableArchitecture
import SwiftUI

/// The RHOBEAR account in a sheet: signed out, the providers' sign-in buttons
/// and an emailed link; signed in, "Your Servers" (the account's computers,
/// each reached through the relay), Sign Out and Delete Account.
struct AccountSheet: View {
  let store: StoreOf<AccountFeature>
  @State private var confirmsDelete = false

  var body: some View {
    NavigationStack {
      List {
        if let account = store.account {
          machines(account)
          PlanSection(store: store.scope(state: \.plan, action: \.plan))
          signOut
        } else {
          SignInSection(store: store)
        }
      }
      .navigationTitle(store.account == nil ? "Sign in with RHOBEAR" : "Your Servers")
      .screenName("RHOBEAR Account")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close") { store.send(.dismissed) }
        }
      }
    }
    .sheet(isPresented: $confirmsDelete) {
      DeleteAccountSheet { store.send(.deleteConfirmed) }
    }
  }

  @ViewBuilder private func machines(_ account: RhobearAccount) -> some View {
    Section {
      if let machines = store.machines, !machines.isEmpty {
        ForEach(machines) { machine in
          Button { store.send(.machineTapped(machine)) } label: { row(machine) }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("account-server-\(machine.id)")
        }
      } else if store.isLoadingMachines {
        ProgressView()
          .frame(maxWidth: .infinity)
          .accessibilityLabel("Loading your servers")
      } else if store.machines != nil {
        Text("No servers on your account yet. Open OpenRho desktop on your server and sign in there with the same account.")
          .foregroundStyle(.secondary)
      }
      if store.error != nil, !store.isLoadingMachines {
        Button("Try Again") { store.send(.refreshed) }
      }
    } header: {
      if let email = account.email { Text("Signed in as \(email)").textCase(nil) }
    } footer: {
      AccountMessages(store: store)
    }
  }

  private func row(_ machine: RhobearMachine) -> some View {
    HStack(spacing: 12) {
      Image(systemName: "desktopcomputer")
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(machine.name)
        Text(machine.isOnline ? "Online" : "Offline")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
    }
    .contentShape(.rect)
    .accessibilityElement(children: .combine)
  }

  private var signOut: some View {
    Section {
      Button(store.isSigningOut ? "Signing out…" : "Sign Out") { store.send(.signOutTapped) }
        .disabled(store.isSigningOut || store.isDeleting)
        .accessibilityIdentifier("account-sign-out")
      Button(store.isDeleting ? "Deleting your account…" : "Delete Account…", role: .destructive) {
        confirmsDelete = true
      }
      .disabled(store.isDeleting || store.isSigningOut)
      .accessibilityIdentifier("account-delete")
    }
  }
}

/// What went wrong, or how a deletion went.
private struct AccountMessages: View {
  let store: StoreOf<AccountFeature>

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let notice = store.notice { Text(notice) }
      if let error = store.error {
        Label(error, systemImage: "exclamationmark.triangle")
          .foregroundStyle(ThemePalette.stopped)
      }
    }
    .font(.footnote)
  }
}

private struct SignInSection: View {
  let store: StoreOf<AccountFeature>

  var body: some View {
    Section {
      SignInWays(store: store)
    } header: {
      Text("Reach the servers on your account from anywhere, no address or password needed.")
        .font(.subheadline)
        .textCase(nil)
        .padding(.bottom, 8)
    } footer: {
      AccountMessages(store: store)
    }
  }
}

/// The providers' buttons and the emailed link: rows of a list, or a column of a page.
private struct SignInWays: View {
  let store: StoreOf<AccountFeature>
  @State private var email = ""
  @State private var showsEmail = false
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    if let methods = store.methods, !methods.isEmpty {
      VStack(spacing: 12) {
        ForEach(SignInProvider.allCases.filter { methods.contains($0.rawValue) }, id: \.self) { provider in
          SignInButton(provider: provider, dark: colorScheme == .dark) {
            store.send(.signInTapped(method: provider.rawValue, email: nil))
          }
        }
      }
      .disabled(store.isWorking)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      if methods.contains("email") { emailRows }
    } else if store.isLoadingMethods {
      ProgressView()
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Loading")
    } else {
      if store.methods != nil {
        Text("Sign-in isn’t available right now.")
          .foregroundStyle(.secondary)
      }
      Button("Try Again") { store.send(.refreshed) }
    }
  }

  private var typed: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var isValid: Bool { (3...254).contains(typed.count) && typed.contains("@") && !typed.contains(" ") }

  @ViewBuilder private var emailRows: some View {
    if let sentTo = store.emailSentTo {
      Text("We sent a sign-in link to \(sentTo). Open it on this \(ThisDevice.name).")
        .foregroundStyle(.secondary)
    } else if showsEmail {
      TextField("Email", text: $email, prompt: Text(verbatim: "you@example.com"))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(.emailAddress)
        .textContentType(.emailAddress)
        .submitLabel(.send)
        .onSubmit(send)
      Button("Send the Link", action: send)
        .disabled(!isValid || store.isWorking)
    } else {
      Button("Email Me a Sign-In Link Instead") { showsEmail = true }
        .disabled(store.isWorking)
    }
  }

  private func send() {
    guard isValid, !store.isWorking else { return }
    store.send(.signInTapped(method: "email", email: typed))
  }
}

/// The same ways in on the first start's own page.
struct SignInOptions: View {
  let store: StoreOf<AccountFeature>

  var body: some View {
    VStack(spacing: 12) {
      SignInWays(store: store)
      AccountMessages(store: store)
    }
    .task { store.send(.refreshed) }
  }
}

/// Connect your computer, signed in: the account's computers, as they appear.
struct AccountComputers: View {
  let store: StoreOf<AccountFeature>

  var body: some View {
    VStack(spacing: 8) {
      ForEach(store.machines ?? []) { machine in
        StartRow(title: machine.name, note: machine.isOnline ? "Online" : "Offline", action: { store.send(.machineTapped(machine)) }) {
          Image(systemName: "desktopcomputer")
            .font(.title3)
            .foregroundStyle(ThemePalette.accent)
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
        }
        .accessibilityIdentifier("account-server-\(machine.id)")
      }
      AccountMessages(store: store)
    }
    .task { await store.send(.computersWatched).finish() }
  }
}

/// The providers with a button of their own, in Apple's asked-for order.
private enum SignInProvider: String, CaseIterable {
  case apple, google, github
}

/// One provider's button in its own colours, light and dark (Apple HIG, Google
/// Identity and GitHub logo guidelines), the same as RHOBEAR's web sign-in.
private struct SignInButton: View {
  let provider: SignInProvider
  let dark: Bool
  let action: () -> Void
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        mark
          .frame(width: 20, height: 20)
          .accessibilityHidden(true)
        Text(title)
          .font(.body.weight(.medium))
          .multilineTextAlignment(.center)
      }
      .foregroundStyle(ink)
      .padding(.horizontal, 20)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, minHeight: 50)
      .background(ground, in: .capsule)
      .overlay { Capsule().strokeBorder(edge) }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .opacity(isEnabled ? 1 : 0.6)
    .accessibilityIdentifier("account-sign-in-\(provider.rawValue)")
  }

  @ViewBuilder private var mark: some View {
    switch provider {
    case .apple: Image(systemName: "apple.logo").resizable().scaledToFit()
    // Google's G keeps its four colours; Apple's and GitHub's marks take the button's ink.
    case .google: Image("SignInGoogle").resizable().scaledToFit()
    case .github: Image("SignInGitHub").resizable().scaledToFit()
    }
  }

  private var title: String {
    switch provider {
    case .apple: "Sign in with Apple"
    case .google: "Sign in with Google"
    case .github: "Sign in with GitHub"
    }
  }

  private var ground: Color {
    switch provider {
    case .apple: dark ? .white : .black
    case .google: dark ? Color(hex: 0x131314) : .white
    case .github: dark ? Color(hex: 0xF6F8FA) : Color(hex: 0x24292F)
    }
  }

  private var ink: Color {
    switch provider {
    case .apple: dark ? .black : .white
    case .google: dark ? Color(hex: 0xE3E3E3) : Color(hex: 0x1F1F1F)
    case .github: dark ? Color(hex: 0x24292F) : .white
    }
  }

  private var edge: Color {
    provider == .google ? (dark ? Color(hex: 0x8E918F) : Color(hex: 0x747775)) : ground
  }
}

private extension Color {
  init(hex: Int) {
    self.init(
      red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
    )
  }
}

/// What deleting the account does, and the choice to go without a copy of the
/// data, before the button works.
private struct DeleteAccountSheet: View {
  let onDelete: () -> Void
  @State private var declinesCopy = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          Text("This deletes your whole RHOBEAR account, not only this app: your saved data, your API keys and any server you rent from us, with everything on it. Unused credit is lost. It can’t be undone.")
          Link("What goes, what we must keep and how to get a copy first", destination: URL(string: "https://rhobear.ai/delete-account")!)
        }
        Section {
          Toggle("I don’t need a copy of my data", isOn: $declinesCopy)
            .accessibilityIdentifier("account-delete-no-copy")
          Button("Delete Account", role: .destructive) {
            dismiss()
            onDelete()
          }
          .disabled(!declinesCopy)
          .accessibilityIdentifier("account-delete-confirm")
        }
      }
      .navigationTitle("Delete Your RHOBEAR Account?")
      .screenName("Delete RHOBEAR Account")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
    }
  }
}
