import ComposableArchitecture
import PhoneMail
import SwiftUI

/// Settings › Models on this iPhone › Mail: what came in, what the model says of it, and the mailboxes.
struct PhoneMailView: View {
  @State private var storeSlot = MadeOnce<StoreOf<PhoneMailFeature>>()

  private var store: StoreOf<PhoneMailFeature> {
    storeSlot.make { Store(initialState: PhoneMailFeature.State()) { PhoneMailFeature() } }
  }

  var body: some View {
    List {
      intro
      if !store.mail.boxes.isEmpty {
        check
        mails("Needs You", store.matter)
        mails("Not Sorted Yet", store.unsorted)
        rest
        boxes
      }
      add
    }
    .listSectionSpacing(.compact)
    .navigationTitle("Mail on This iPhone")
    .navigationBarTitleDisplayMode(.inline)
    .screenName("Settings › Models on this iPhone › Mail")
    // Strangers’ words and an address, out of problem reports and voice screenshots.
    .hidesFromScreenshots()
    .task { store.send(.task) }
    .onDisappear { store.send(.disappeared) }
    .alert(
      "Remove This Mailbox?",
      isPresented: Binding(get: { store.confirmingRemove != nil }, set: { if !$0 { store.send(.removeCancelled) } }),
      presenting: store.confirmingRemove
    ) { _ in
      Button("Remove", role: .destructive) { store.send(.removeConfirmed) }
      Button("Keep It", role: .cancel) { store.send(.removeCancelled) }
    } message: { box in
      Text("The password for \(box.address) and everything read from it leave this iPhone. Your mail stays where it is.")
    }
  }

  private var intro: some View {
    Section {
      VStack(alignment: .leading, spacing: 8) {
        Text("This iPhone fetches your mail itself, and a model on it says what needs you. Nothing goes to us or to your computer.")
        if !store.hasModel {
          Text("Get a model under Models on this iPhone and it tells you what matters.")
            .accessibilityIdentifier("mail-no-model")
        }
      }
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 10, trailing: 20))
    }
  }

  private var check: some View {
    Section {
      HStack(spacing: 8) {
        Button { store.send(.checkTapped) } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(store.working == .checking ? "Checking…" : "Check Now")
              .font(.body.weight(.semibold))
            if let checkedAt = store.mail.checkedAt {
              Text("Last look: \(AtWorkNowFeature.relativeWords(since: checkedAt, now: Date()))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
          }
        }
        .disabled(store.working != nil)
        .accessibilityIdentifier("mail-check")
        if store.working == .checking { working }
      }
      Toggle("Check by Itself", isOn: Binding(get: { store.mail.byItself }, set: { store.send(.byItselfChanged($0)) }))
        .accessibilityIdentifier("mail-by-itself")
    } footer: {
      VStack(alignment: .leading, spacing: 4) {
        Text("Your iPhone decides when it looks, often a few times a day. Not after you close the app by swiping it away.")
        if store.mail.byItself, !store.mayNotify {
          Text("Notifications are off for this app, so you won’t get one. Turn them on in the iPhone’s settings.")
        }
      }
    }
  }

  @ViewBuilder
  private var working: some View {
    Spacer(minLength: 8)
    ProgressView()
    Button("Cancel") { store.send(.cancelTapped) }
      .buttonStyle(.borderless)
      .openCodeTapTarget(accessibility: false)
  }

  @ViewBuilder
  private func mails(_ title: String, _ items: [PhoneMailItem]) -> some View {
    if !items.isEmpty {
      Section(title) {
        ForEach(items) { MailRow(item: $0) }
      }
    }
  }

  @ViewBuilder
  private var rest: some View {
    if !store.rest.isEmpty {
      Section {
        DisclosureGroup(isExpanded: Binding(get: { store.showsRest }, set: { _ in store.send(.restTapped) })) {
          ForEach(store.rest) { MailRow(item: $0) }
        } label: {
          Text("Nothing urgent (\(store.rest.count))")
            .foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("mail-rest")
      }
    }
  }

  private var boxes: some View {
    Section("Mailboxes") {
      ForEach(store.mail.boxes) { box in
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text(box.address)
            if let problem = box.problem {
              Text(problem)
                .font(.subheadline)
                .foregroundStyle(.red)
            }
          }
          Spacer(minLength: 8)
          Button("Remove", role: .destructive) { store.send(.removeTapped(box.id)) }
            .buttonStyle(.borderless)
            .openCodeTapTarget(accessibility: false)
        }
      }
    }
  }

  private var add: some View {
    Section {
      field("Mail address", store.address, .emailAddress, "mail-address") { store.send(.addressChanged($0)) }
      if store.asksServer {
        field("Server, such as imap.example.com", store.host, .URL, "mail-server") { store.send(.hostChanged($0)) }
        field("Port", store.port, .numberPad, "mail-port") { store.send(.portChanged($0)) }
      }
      if store.takesPassword {
        SecureField(store.maker?.appPassword == false ? "Password" : "App password", text: Binding(get: { store.password }, set: { store.send(.passwordChanged($0)) }))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.go)
          .onSubmit { store.send(.addTapped) }
          .accessibilityIdentifier("mail-password")
      }
      if let problem = store.problem {
        Label(problem, systemImage: "exclamationmark.circle")
          .font(.subheadline)
          .accessibilityIdentifier("mail-problem")
      }
      if let maker = store.maker {
        VStack(alignment: .leading, spacing: 2) {
          Link(
            !maker.takesPassword ? "Read Why at \(maker.name)" : maker.appPassword ? "How to Make One at \(maker.name)" : "How to Allow It at \(maker.name)",
            destination: maker.help
          )
            .font(.subheadline)
          Text("Opens \(maker.helpHost)")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      HStack(spacing: 8) {
        Button("Add a Mailbox") { store.send(.addTapped) }
          .font(.body.weight(.semibold))
          .disabled(!store.canAdd)
          .accessibilityIdentifier("mail-add")
        if store.working == .adding { working }
      }
    } header: {
      Text("Add a Mailbox")
    } footer: {
      Text(footer)
    }
  }

  private var footer: String {
    if let maker = store.maker {
      if maker.takesPassword, !maker.appPassword {
        return "\(maker.name) takes your usual password, once its mail settings let other programs read your mail. It stays on this iPhone."
      }
      return maker.takesPassword
        ? "An app password is one \(maker.name) makes just for this app. You can take it back there any time. It stays on this iPhone."
        : "\(maker.name) only lets apps in through its own sign-in page. That doesn’t work here yet."
    }
    return store.asksServer
      ? "The help page of your mail company names its IMAP server. The port is almost always 993."
      : "It only reads: nothing in your mailbox changes, and your mail stays unread. The password stays on this iPhone."
  }

  private func field(
    _ title: String, _ text: String, _ keyboard: UIKeyboardType, _ id: String, change: @escaping (String) -> Void
  ) -> some View {
    TextField(title, text: Binding(get: { text }, set: change))
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .keyboardType(keyboard)
      .accessibilityLabel(title)
      .accessibilityIdentifier(id)
  }
}

/// The sender and subject as they stand in the mail, and under them, marked as such, what the model says. Nothing here is a link.
private struct MailRow: View {
  let item: PhoneMailItem

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(verbatim: item.sender.isEmpty ? "No sender" : item.sender)
          .font(.body.weight(.semibold))
          .lineLimit(1)
        Spacer(minLength: 8)
        Text(AtWorkNowFeature.relativeWords(since: item.at, now: Date()))
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Text(verbatim: item.subject.isEmpty ? "No subject" : item.subject)
        .lineLimit(2)
      if let line = item.line {
        Text(verbatim: "The model says: \(line)")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
