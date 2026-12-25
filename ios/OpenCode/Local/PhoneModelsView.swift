import ComposableArchitecture
import PhoneLibrary
import SwiftUI

/// Settings › Models on this iPhone: what answers on the phone itself, the
/// space it takes, what else would fit, and a search of Hugging Face.
struct PhoneModelsView: View {
  /// Before there is a computer: with a model ready, opens the first chat with it.
  var onChat: (() -> Void)?
  @State private var storeSlot = MadeOnce<StoreOf<PhoneModelsFeature>>()
  @State private var showsTooBig = false

  /// Made once for the page's lifetime: a store built in `init` would open its
  /// shared keys again on every render of the page above.
  private var store: StoreOf<PhoneModelsFeature> {
    storeSlot.make {
      Store(initialState: PhoneModelsFeature.State()) { PhoneModelsFeature() }
    }
  }

  var body: some View {
    List {
      introSection
      if store.isReading, store.catalog.isEmpty { readingSection }
      if store.link == .offline { noInternetSection }
      if store.readyNote != nil || store.freedNote != nil || store.deleteFailedNote != nil { noteSection }
      onPhoneSection
      offeredSection(.well)
      offeredSection(.slowly)
      tooBigSection
      voicesSection
      connectorsSection
      searchSection
      if store.showsKeyField { keySection }
    }
    .listSectionSpacing(.compact)
    .safeAreaInset(edge: .bottom) {
      if let onChat, store.apple?.isReady == true || !store.readyOffers.isEmpty {
        Button {
          Task {
            await store.send(.chatTapped).finish()
            onChat()
          }
        } label: {
          Text("Start a Chat")
            .frame(maxWidth: .infinity)
        }
        .openCodePrimaryButton()
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
        .accessibilityIdentifier("models-start-chat")
      }
    }
    .navigationTitle("Models on this iPhone")
    .navigationBarTitleDisplayMode(.inline)
    .screenName("Settings › Models on this iPhone")
    .task { store.send(.task) }
    .onDisappear { store.send(.disappeared) }
    .refreshable { await store.send(.refreshPulled).finish() }
    .alert(
      "Use Mobile Data?",
      isPresented: Binding(
        get: { store.askingMobile != nil },
        set: { if !$0 { store.send(.mobileDataRefused) } }
      ),
      presenting: store.askingMobile
    ) { offer in
      Button("Download") { store.send(.mobileDataAllowed(offer.id)) }
      Button("Wait for Wi-Fi", role: .cancel) { store.send(.mobileDataRefused) }
    } message: { offer in
      Text("\(offer.card.name) is \(PhoneBytes.gigabytes(offer.card.bytes)). Getting it now uses your mobile data.")
    }
    .alert(
      "Delete This Model?",
      isPresented: Binding(
        get: { store.confirmingDelete != nil },
        set: { if !$0 { store.send(.deleteCancelled) } }
      ),
      presenting: store.confirmingDelete
    ) { offer in
      Button("Delete", role: .destructive) { store.send(.deleteConfirmed(offer.id)) }
      Button("Keep It", role: .cancel) { store.send(.deleteCancelled) }
    } message: { offer in
      Text(deleteMessage(for: offer))
    }
    .sheet(
      item: Binding(
        get: { store.detailsFor },
        set: { if $0 == nil { store.send(.detailsDismissed) } }
      )
    ) { hit in
      PhoneModelFilesSheet(store: store, hit: hit)
    }
  }

  // MARK: Sections

  private var introSection: some View {
    Section {
      Text("They answer on the phone itself. Free, without internet. Your words stay on it, unless you let a connector use them.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 10, trailing: 20))
    }
  }

  /// The page's own loading state, before anything is on it.
  private var readingSection: some View {
    Section {
      HStack(spacing: 8) {
        ProgressView()
        Text("Checking what is on this iPhone")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)
    }
  }

  /// No internet: the page says so once, at the top, and rows keep their own
  /// sentence when a download or a search fails.
  private var noInternetSection: some View {
    Section {
      Label("The iPhone isn’t on the internet right now.", systemImage: "wifi.slash")
        .font(.subheadline)
    } footer: {
      Text("Models already on the phone still answer. Downloads and search wait for Wi-Fi or mobile data.")
    }
  }

  private var noteSection: some View {
    Section {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Label(
          store.deleteFailedNote ?? store.readyNote ?? store.freedNote ?? "",
          systemImage: store.deleteFailedNote == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        )
          .font(.subheadline)
          .accessibilityIdentifier("models-note")
        Spacer(minLength: 8)
        Button("Done") { store.send(.noteDismissed) }
          .font(.subheadline.weight(.semibold))
          .openCodeTapTarget()
      }
    }
  }

  private var onPhoneSection: some View {
    Section {
      if store.isEmpty, !store.isReading {
        Text(emptyText)
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      if let apple = store.apple {
        AppleModelRow(apple: apple, isInUse: store.inUse == PhoneModelsFeature.appleID) {
          store.send(.useTapped(PhoneModelsFeature.appleID))
        }
      }
      ForEach(store.onPhone) { offer in
        PhoneModelRow(store: store, offer: offer)
      }
    } header: {
      Text("On this iPhone")
    } footer: {
      Text(spaceLine)
    }
  }

  private var emptyText: String {
    if !store.state.offered(.well).isEmpty {
      return "Nothing is on this iPhone yet. The models under Runs well here fit it."
    }
    return "Nothing is on this iPhone yet."
  }

  /// "3.9 GB used, 41 GB free."
  private var spaceLine: String {
    guard store.usedBytes > 0 else { return "No space used yet." }
    guard let memory = store.memory else { return "\(store.spaceUsed) used." }
    return "\(store.spaceUsed) used, \(PhoneBytes.text(memory.freeBytes)) free."
  }

  private func offeredSection(_ verdict: PhoneModelVerdict) -> some View {
    let offers = store.state.offered(verdict)
    return Group {
      if !offers.isEmpty {
        Section {
          ForEach(offers) { offer in
            PhoneModelRow(store: store, offer: offer)
          }
        } header: {
          Text(verdict.title)
        } footer: {
          switch verdict {
          case .well:
            EmptyView()
          case .slowly:
            Text("These answer here, but you will wait longer for each one.")
          case .no:
            EmptyView()
          }
        }
      }
    }
  }

  private var tooBigSection: some View {
    let offers = store.state.offered(.no)
    return Group {
      if !offers.isEmpty {
        Section {
          DisclosureGroup(isExpanded: $showsTooBig) {
            ForEach(offers) { offer in
              TooBigRow(offer: offer)
            }
          } label: {
            Text(offers.count == 1 ? "1 model" : "\(offers.count) models")
          }
        } header: {
          Text(PhoneModelVerdict.no.title)
        } footer: {
          Text("These need more room than this iPhone has. They are here so you know what is out there.")
        }
      }
    }
  }

  @ViewBuilder
  private var voicesSection: some View {
    let voices = store.state.offeredVoices
    if !voices.isEmpty {
      Section {
        ForEach(voices) { offer in
          PhoneModelRow(store: store, offer: offer)
        }
      } header: {
        Text("Voices")
      } footer: {
        Text("They read answers aloud on the phone itself, without internet.")
      }
    }
  }

  private var connectorsSection: some View {
    Section {
      NavigationLink("Connectors") { PhoneConnectorsView() }
        .accessibilityIdentifier("models-connectors")
      NavigationLink("Mail") { PhoneMailView() }
        .accessibilityIdentifier("models-mail")
    } footer: {
      Text("Give the models on this iPhone something to work with, like a search. They ask you before they use it. In Mail, one reads what comes in and says what needs you.")
    }
  }

  private var searchSection: some View {
    Section {
      HStack(spacing: 8) {
        TextField(
          "Model name or maker",
          text: Binding(
            get: { store.searchText },
            set: { store.send(.searchTextChanged($0)) }
          )
        )
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.search)
        .onSubmit { store.send(.searchSubmitted) }
        .accessibilityLabel("Search Hugging Face")
        .accessibilityIdentifier("models-search-field")
        Button("Search") { store.send(.searchSubmitted) }
          .openCodeTapTarget()
          .disabled(store.query.count < 2)
      }

      if let hint = store.searchHint {
        Text(hint)
          .font(.footnote)
          .foregroundStyle(.secondary)
      }

      if store.isSearching {
        HStack(spacing: 8) {
          ProgressView()
          Text("Searching")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
      }

      if let error = store.searchError {
        Text(error)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("models-search-error")
      }

      if store.hasSearched, store.searchResults.isEmpty, !store.isSearching, store.searchError == nil {
        Text("No models match “\(store.query)”.")
          .font(.subheadline)
        Text("Try the maker’s name, or fewer words.")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }

      ForEach(store.searchResults) { hit in
        Button { store.send(.hitTapped(hit)) } label: {
          SearchResultRow(hit: hit)
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("models-search-result")
      }

      if !store.showsKeyField {
        Button("Use My Own Key") { store.send(.keyFieldToggled) }
          .font(.subheadline)
          .openCodeTapTarget(accessibility: false)
      }
    } header: {
      Text("Search Hugging Face")
    } footer: {
      Text("Each result says how it would run on this iPhone before you get it.")
    }
  }

  private var keySection: some View {
    Section {
      SecureField("Your Hugging Face key", text: keyBinding)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .textContentType(.password)
        .accessibilityIdentifier("models-key-field")

      HStack(spacing: 8) {
        Button("Check Key") { store.send(.keyCheckTapped) }
          .openCodeTapTarget()
          .disabled(store.isCheckingKey || !store.isKeySaved)
        if store.isCheckingKey { ProgressView() }
      }

      if let check = store.keyCheck {
        Text(check.words)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("models-key-check")
      }
    } header: {
      Text("Your Hugging Face Key")
    } footer: {
      Text("Kept on this iPhone only, and used only for models that ask for one.")
    }
  }

  private var keyBinding: Binding<String> {
    Binding(
      get: { store.huggingFaceKey ?? "" },
      set: { store.send(.keyEdited($0)) }
    )
  }

  private func deleteMessage(for offer: PhoneModelOffer) -> String {
    let bytes = store.state.savedBytes(offer.id)
    guard bytes > 0 else { return "This model leaves the list. You can get it again later." }
    return "\(PhoneBytes.text(bytes)) comes back to the iPhone. You can get it again later."
  }
}

/// "Alibaba · China · 2.7 GB", with an unknown country left out rather than guessed.
private func modelLine(_ card: PhoneModelCard) -> String {
  // A voice is a fifth of a gigabyte: megabytes say it better.
  [card.maker, card.country, card.files == nil ? PhoneBytes.gigabytes(card.bytes) : PhoneBytes.text(card.bytes)]
    .filter { !$0.isEmpty }
    .joined(separator: " · ")
}

/// Apple's own model: first on the page, ready at once, nothing to download.
private struct AppleModelRow: View {
  let apple: AppleOnDeviceModel
  let isInUse: Bool
  let onUse: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private var status: String {
    isInUse ? "In Use" : (apple.isReady ? "Ready" : "Not Ready")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Group {
        if dynamicTypeSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 2) {
            name
            statusText
          }
        } else {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            name
            Spacer(minLength: 8)
            statusText
          }
        }
      }
      Text("Apple · United States · Built in")
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(apple.isReady
        ? "Answers short questions and fixes your writing. It is already here, so there is nothing to download."
        : "Turn on Apple Intelligence in Settings to use it. It is already here, so there is nothing to download.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
      if apple.isReady, !isInUse {
        Button("Use", action: onUse)
          .font(.subheadline.weight(.semibold))
          .openCodeTapTarget()
          .accessibilityLabel("Use \(apple.name)")
      }
    }
    .padding(.vertical, 4)
    .accessibilityIdentifier("models-apple-row")
  }

  private var name: some View {
    Text(apple.name)
      .font(.body.weight(.semibold))
  }

  private var statusText: some View {
    Text(status)
      .font(.caption)
      .foregroundStyle(.secondary)
  }
}

/// One model on the page: its name, maker, size, what it is good for, and the
/// one control its state calls for.
private struct PhoneModelRow: View {
  let store: StoreOf<PhoneModelsFeature>
  let offer: PhoneModelOffer
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Shared(.listenVoice) private var listenVoice

  private var state: PhoneModelState { store.state.stateOf(offer.id) }
  private var isInUse: Bool { offer.isVoice ? listenVoice == PhoneVoice.id : store.inUse == offer.id }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      title
      Text(modelLine(offer.card))
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(offer.purpose)
        .font(.subheadline)
        .foregroundStyle(.secondary)
      if offer.card.usesTools {
        Label("Can use your connectors", systemImage: "link")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      stateArea
    }
    .padding(.vertical, 4)
    .accessibilityIdentifier("models-row-\(offer.id)")
  }

  private var title: some View {
    Group {
      if dynamicTypeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 2) {
          name
          badge
        }
      } else {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          name
          Spacer(minLength: 8)
          badge
        }
      }
    }
  }

  private var name: some View {
    Text(offer.card.name)
      .font(.body.weight(.semibold))
  }

  @ViewBuilder
  private var badge: some View {
    if let word = badgeWord {
      Text(word)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  private var badgeWord: String? {
    switch state {
    case .ready: isInUse ? "In Use" : "Ready"
    case .paused: "Paused"
    case .checking: "Checking"
    case .loading, .failed, .none: nil
    }
  }

  @ViewBuilder
  private var stateArea: some View {
    switch state {
    case .none:
      controls

    case let .loading(done, of):
      ProgressView(value: Double(done), total: Double(max(of, 1)))
        .accessibilityLabel("Downloading \(offer.card.name)")
        .accessibilityValue(PhoneBytes.progress(done: done, of: of))
      Text(PhoneBytes.progress(done: done, of: of))
        .font(.footnote)
        .foregroundStyle(.secondary)
      controls

    case let .paused(done, of):
      Text("Paused at \(PhoneBytes.progress(done: done, of: of))")
        .font(.footnote)
        .foregroundStyle(.secondary)
      controls

    case .checking:
      HStack(spacing: 8) {
        ProgressView()
        Text("Checking the file")
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)

    case .ready:
      controls

    case let .failed(failure):
      Text(failure.pageWords)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("models-failure")
      controls
    }
  }

  private var controls: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 16) {
        controlButtons
        Spacer(minLength: 0)
      }
      VStack(alignment: .leading, spacing: 4) {
        controlButtons
      }
    }
    .font(.subheadline.weight(.semibold))
    .buttonStyle(.borderless)
  }

  @ViewBuilder
  private var controlButtons: some View {
    switch state {
    case .none:
      actionButton("Download") { store.send(.loadTapped(offer.id)) }
        .accessibilityLabel("Download \(offer.card.name)")
    case .loading:
      actionButton("Pause") { store.send(.pausedTapped(offer.id)) }
        .accessibilityLabel("Pause \(offer.card.name)")
    case .paused:
      actionButton("Resume") { store.send(.resumedTapped(offer.id)) }
        .accessibilityLabel("Resume \(offer.card.name)")
    case .checking:
      EmptyView()
    case .ready:
      if !isInUse {
        actionButton("Use") {
          if offer.isVoice { $listenVoice.withLock { $0 = PhoneVoice.id } } else { store.send(.useTapped(offer.id)) }
        }
          .accessibilityLabel("Use \(offer.card.name)")
      }
    case let .failed(failure):
      actionButton(failure.actionTitle) { act(failure) }
        .accessibilityLabel("\(failure.actionTitle) \(offer.card.name)")
    }
    if state != .none {
      actionButton("Delete", role: .destructive) { store.send(.deleteTapped(offer.id)) }
        .accessibilityLabel("Delete \(offer.card.name)")
    }
  }

  private func actionButton(
    _ title: String, role: ButtonRole? = nil, action: @escaping () -> Void
  ) -> some View {
    Group {
      if let role {
        Button(title, role: role, action: action)
      } else {
        Button(title, action: action)
      }
    }
    .openCodeTapTarget()
  }

  private func act(_ failure: PhoneModelFailure) {
    switch failure.action {
    case .tryAgain:
      store.send(.loadTapped(offer.id))
    case .useMobileData:
      store.send(.mobileDataAllowed(offer.id))
    case let .openPage(repo):
      store.send(.openPageTapped(repo))
    case .remove:
      store.send(.removeTapped(offer.id))
    }
  }
}

/// One model that is too big for this iPhone, folded away with the others.
private struct TooBigRow: View {
  let offer: PhoneModelOffer

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(offer.card.name)
        .font(.subheadline.weight(.semibold))
      Text(modelLine(offer.card))
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(offer.purpose)
        .font(.footnote)
        .foregroundStyle(.secondary)
      if offer.card.usesTools {
        Label("Can use your connectors", systemImage: "link")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

/// One search result: its name, its address on Hugging Face, and the verdict.
private struct SearchResultRow: View {
  let hit: PhoneModelSearchHit

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(hit.title ?? hit.hit.repo)
        .font(.subheadline.weight(.semibold))
      Text(hit.hit.repo)
        .font(.caption)
        .foregroundStyle(.secondary)
      HStack(spacing: 6) {
        Text(hit.verdict?.shortTitle ?? "Not checked")
        if hit.hit.isGated {
          Text("· Needs an account")
        }
      }
      .font(.caption)
      .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A search hit's files, with the size each one takes on the iPhone. A model
/// behind the maker's terms also asks for the person's own Hugging Face key.
private struct PhoneModelFilesSheet: View {
  let store: StoreOf<PhoneModelsFeature>
  let hit: PhoneModelSearchHit
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        if store.isLoadingDetails {
          HStack(spacing: 8) {
            ProgressView()
            Text("Checking the files")
              .foregroundStyle(.secondary)
          }
        } else if let error = store.detailsError {
          Text(error)
            .font(.subheadline)
          Button("Try Again") { store.send(.hitTapped(hit)) }
            .openCodeTapTarget()
          if hit.hit.isGated {
            gatedSection(repo: hit.hit.repo)
          }
        } else if let details = store.details {
          filesSection(details)
          if let error = store.prepareError {
            Section {
              Text(error)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("models-file-error")
            }
          }
          if let purpose = details.purpose {
            Section {
              Text(purpose)
                .font(.subheadline)
            }
          }
          if let licence = details.licence {
            Section {
              LabeledContent("Licence", value: licence)
            } footer: {
              Text("What the maker allows you to do with it.")
            }
          }
          if details.isGated {
            gatedSection(repo: details.repo)
          }
        }
      }
      .navigationTitle(hit.title ?? hit.hit.repo)
      .navigationBarTitleDisplayMode(.inline)
      .screenName("Models on this iPhone › Files")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
        }
      }
    }
  }

  private func filesSection(_ details: PhoneModelDetails) -> some View {
    let files = details.filesInOrder
    let fits = files.first { $0.verdict == .well }?.id
    return Section {
      if files.isEmpty {
        Text("This model has no file this iPhone can read.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      ForEach(files) { file in
        FileRow(store: store, file: file, fits: file.id == fits)
      }
    } header: {
      Text("Files")
    } footer: {
      Text("Each file says how it would run on this iPhone. Download the one you want.")
    }
  }

  private func gatedSection(repo: String) -> some View {
    Section {
      Text("Hugging Face wants an account that accepted the maker’s terms before it hands this file over.")
        .font(.subheadline)
      Button("Open the Page") { store.send(.openPageTapped(repo)) }
        .openCodeTapTarget()
      SecureField("Your Hugging Face key", text: keyBinding)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .textContentType(.password)
        .accessibilityIdentifier("models-key-field")
      HStack(spacing: 8) {
        Button("Check Key") { store.send(.keyCheckTapped) }
          .openCodeTapTarget()
          .disabled(store.isCheckingKey || !store.isKeySaved)
        if store.isCheckingKey { ProgressView() }
      }
      if let check = store.keyCheck {
        Text(check.words)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("models-key-check")
      }
    } header: {
      Text("This Model Asks for a Key")
    } footer: {
      Text("Kept on this iPhone only, and used only for models that ask for one.")
    }
  }

  private var keyBinding: Binding<String> {
    Binding(
      get: { store.huggingFaceKey ?? "" },
      set: { store.send(.keyEdited($0)) }
    )
  }
}

/// One file of a found model: the size, its technical name small under it, how
/// it would run here, and the one control that gets it. A file too big for this
/// iPhone says so and has no button.
private struct FileRow: View {
  let store: StoreOf<PhoneModelsFeature>
  let file: PhoneFoundFile
  let fits: Bool

  private var isPreparing: Bool { store.preparingFile == file.id }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(PhoneBytes.text(file.bytes))
          .font(.subheadline)
        if let shape = file.shape {
          Text("· \(shape)")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer(minLength: 8)
        if file.verdict != .no {
          if isPreparing {
            ProgressView()
          } else {
            Button("Download") { store.send(.fileTapped(file)) }
              .font(.subheadline.weight(.semibold))
              .openCodeTapTarget()
              .disabled(store.preparingFile != nil)
              .accessibilityLabel("Download \(file.name)")
          }
        }
      }
      Text(file.name)
        .font(.caption.monospaced())
        .foregroundStyle(.secondary)
      Text(verdictLine)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .padding(.vertical, 2)
    .buttonStyle(.borderless)
    .accessibilityIdentifier("models-file-\(file.id)")
  }

  private var verdictLine: String {
    switch file.verdict {
    case .well:
      fits ? "Fits this iPhone" : PhoneModelVerdict.well.shortTitle
    case .slowly:
      PhoneModelVerdict.slowly.shortTitle
    case .no:
      "Too big for this iPhone"
    }
  }
}
