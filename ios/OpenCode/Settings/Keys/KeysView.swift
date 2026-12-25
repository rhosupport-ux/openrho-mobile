import ComposableArchitecture
import SwiftUI

/// Settings › Keys: the makers this computer holds a key for, Add a Key, and
/// a pick between several saved keys. It lists what the computer lists and
/// never a key itself.
struct KeysView: View {
  @State private var store: StoreOf<KeysFeature>
  private let onSaved: () -> Void

  init(server: OpenCodeServer, onSaved: @escaping () -> Void = {}) {
    _store = State(initialValue: Store(initialState: KeysFeature.State(server: server)) {
      KeysFeature()
    })
    self.onSaved = onSaved
  }

  var body: some View {
    List {
      if store.makers != nil, !store.needsDoor {
        Section {
          Button { store.send(.addKeyTapped) } label: {
            Label("Add a Key", systemImage: "plus")
          }
          .disabled(store.addableMakers.isEmpty)
          .accessibilityIdentifier("keys-add")
        } footer: {
          Text(footer)
        }

        if store.keyMakers.isEmpty {
          Section {
            Text("No keys yet. Add one here, or add it on your computer.")
              .foregroundStyle(.secondary)
          }
        } else {
          ForEach(store.keyMakers) { maker in
            Section {
              ForEach(maker.keys) { key in
                keyRow(maker, key)
              }
            } header: {
              Label {
                Text(maker.name)
              } icon: {
                ProviderIcon(providerID: maker.id)
                  .frame(width: 18, height: 18)
                  .foregroundStyle(.secondary)
              }
            } footer: {
              if store.isAway, KeyDoor.Provider(rawValue: maker.id) == nil {
                Text("Change this one on your computer.")
              }
            }
          }
        }

        if let error = store.pickError {
          Section {
            Text(error)
              .foregroundStyle(ThemePalette.stopped)
          }
        }
      }
    }
    .overlay { stateView }
    .listSectionSpacing(.compact)
    .navigationTitle("Keys")
    .screenName("Settings › Keys")
    .navigationBarTitleDisplayMode(.inline)
    .task { store.send(.task) }
    .refreshable { await store.send(.task).finish() }
    .onChange(of: store.saved) { _, saved in
      guard saved > 0 else { return }
      onSaved()
    }
    .sheet(item: Binding(
      get: { store.sheet },
      set: { if $0 == nil { store.send(.sheetClosed) } }
    )) { _ in
      AddKeySheet(store: store)
    }
    .fullScreenCover(item: Binding(
      get: { store.scope(state: \.door, action: \.door.presented) },
      set: { if $0 == nil { store.send(.door(.dismiss)) } }
    )) { door in
      KeyDoorView(store: door)
    }
    .accessibilityIdentifier("keys")
  }

  private var footer: String {
    let name = store.server.friendlyName
    let base = KeyDoorWords.neverReads
    return store.isAway
      ? "\(base) \(KeyDoorWords.awayFooter(name))"
      : "\(base) \(KeyDoorWords.keyFooter(name))"
  }

  @ViewBuilder
  private func keyRow(_ maker: KeysFeature.Maker, _ key: KeysFeature.SavedKey) -> some View {
    let pickable = key.canPick
      && (store.isAway ? KeyDoor.Provider(rawValue: maker.id) != nil : true)
      && maker.activeID != key.id
    let row = HStack(spacing: 12) {
      Text(key.title)
      Spacer(minLength: 0)
      if store.pickingID == key.id {
        ProgressView()
      } else if maker.activeID == key.id {
        Label("In Use", systemImage: "checkmark.circle.fill")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
    }
    if pickable {
      Button {
        store.send(.keyPicked(makerID: maker.id, keyID: key.id))
      } label: {
        row
      }
      .foregroundStyle(.primary)
      .disabled(store.pickingID != nil)
      .accessibilityHint("Makes this the key \(maker.name) uses.")
      .accessibilityIdentifier("keys-key-\(key.id)")
    } else {
      row
        .accessibilityIdentifier("keys-key-\(key.id)")
    }
  }

  @ViewBuilder
  private var stateView: some View {
    let name = store.server.friendlyName
    if store.needsDoor {
      ContentUnavailableView {
        Label(KeyDoorWords.title, systemImage: "key.fill")
      } description: {
        Text(KeyDoorWords.unknownPhoneDescription(name))
      } actions: {
        Button(KeyDoorWords.start) { store.send(.doorTapped) }
          .openCodePrimaryButton()
          .accessibilityIdentifier("keys-door")
      }
    } else if let error = store.error {
      switch error {
      case let .unreachable(computer):
        ContentUnavailableView {
          Label("Couldn’t Reach \(computer)", systemImage: "wifi.exclamationmark")
        } description: {
          Text(KeyDoorWords.unreachable(computer))
        } actions: {
          Button("Try Again") { store.send(.task) }
            .openCodeSecondaryButton()
        }
      case .tooOld:
        ContentUnavailableView {
          Label("Update OpenRho on \(name)", systemImage: "desktopcomputer")
        } description: {
          Text("Its version doesn’t have keys yet. Update OpenRho there, then try again.")
        } actions: {
          Button("Try Again") { store.send(.task) }
            .openCodeSecondaryButton()
        }
      case let .other(message):
        ContentUnavailableView {
          Label("Couldn’t Load Keys", systemImage: "exclamationmark.triangle")
        } description: {
          Text(message)
        } actions: {
          Button("Try Again") { store.send(.task) }
            .openCodeSecondaryButton()
        }
      }
    } else if store.makers == nil {
      ProgressView("Loading Keys")
    }
  }
}

/// Choose a maker, paste its key, and see it saved on the computer. The field
/// is emptied the moment it is sent and when the sheet closes.
private struct AddKeySheet: View {
  let store: StoreOf<KeysFeature>
  @State private var key = ""
  @FocusState private var focused: Bool

  var body: some View {
    NavigationStack {
      content
        .navigationTitle("Add a Key")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { store.send(.sheetClosed) }
          }
        }
        .hidesFromScreenshots()
        .screenName("Settings › Keys › Add a Key")
    }
    .onAppear { key = "" }
    .onDisappear { key = "" }
    .accessibilityIdentifier("keys-add-sheet")
  }

  @ViewBuilder
  private var content: some View {
    if let sheet = store.sheet {
      switch sheet {
      case .choosing:
        chooser
      case let .key(maker):
        keyForm(maker, error: nil, saving: false)
      case let .saving(maker):
        keyForm(maker, error: nil, saving: true)
      case let .refused(maker, message):
        keyForm(maker, error: message, saving: false)
      case let .done(maker):
        done(maker)
      }
    } else {
      EmptyView()
    }
  }

  private var chooser: some View {
    List {
      Section {
        ForEach(store.addableMakers) { maker in
          Button {
            store.send(.makerPicked(maker.id))
          } label: {
            HStack(spacing: 12) {
              ProviderIcon(providerID: maker.id)
                .frame(width: 22, height: 22)
                .foregroundStyle(.secondary)
              Text(maker.name)
              Spacer(minLength: 0)
              Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
          }
          .foregroundStyle(.primary)
          .accessibilityIdentifier("keys-maker-\(maker.id)")
        }
      } header: {
        Text("Choose a Maker")
      } footer: {
        Text("The key is saved on \(store.server.friendlyName), not on this phone.")
      }
    }
  }

  private func keyForm(_ maker: KeysFeature.Maker, error: String?, saving: Bool) -> some View {
    List {
      Section {
        SecureField("Paste Your Key", text: $key)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.asciiCapable)
          .focused($focused)
          .disabled(saving)
          .submitLabel(.done)
          .onSubmit { submit() }
          .accessibilityIdentifier("keys-key-field")
      } header: {
        Text("\(maker.name) Key")
      } footer: {
        Text(KeyDoorWords.keyFooter(store.server.friendlyName))
      }

      if let error {
        Section {
          Text(error)
            .foregroundStyle(ThemePalette.stopped)
        }
      }

      Section {
        if saving {
          HStack(spacing: 10) {
            ProgressView()
            Text("Saving…")
          }
        } else {
          Button(error == nil ? "Save Key" : "Try Again") { submit() }
            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .frame(minHeight: 44)
            .accessibilityIdentifier("keys-save")
        }
      }
    }
    .onAppear { focused = true }
  }

  private func done(_ maker: KeysFeature.Maker) -> some View {
    List {
      Section {
        Label("Saved on \(store.server.friendlyName)", systemImage: "checkmark.circle.fill")
          .foregroundStyle(ThemePalette.done)
        Button("Done") { store.send(.sheetClosed) }
          .frame(minHeight: 44)
          .accessibilityIdentifier("keys-done")
      } footer: {
        Text("\(maker.name) uses this key now. \(KeyDoorWords.neverReads)")
      }
    }
  }

  private func submit() {
    let submitted = key
    guard !submitted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    key = ""
    focused = false
    store.send(.keySubmitted(submitted))
  }
}