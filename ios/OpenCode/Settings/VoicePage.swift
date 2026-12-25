import ComposableArchitecture
import SwiftUI

/// The four parts of a talk, in the order it goes.
enum VoicePart: String, CaseIterable, Identifiable {
  case hears = "Hears you"
  case thinks = "Thinks"
  case speaks = "Speaks"
  case turns = "Takes turns"

  var id: Self { self }

  var sign: String {
    switch self {
    case .hears: "VoiceHears"
    case .thinks: "VoiceThinks"
    case .speaks: "VoiceSpeaks"
    case .turns: "VoiceTurns"
    }
  }
}

extension VoiceSettingsFeature.State {
  /// The model on this device's own route; nil while Gemini Live runs on the computer.
  var pageEngine: VoiceEngine? { route == .server(.geminiLive) ? nil : voiceEngine.offered }

  /// What does the thinking, by name.
  var thinksName: String { pageEngine?.title ?? providerCatalog.active.name }

  /// The voice of a live talk; nil when the model behind it brings its own.
  var talkVoice: String? {
    guard let pageEngine else { return nil }
    if pageEngine == .rhobearOmni { return pickedRhoVoice?.name ?? "Automatic" }
    return CallVoicePicker.rowValue(callVoice, engine: pageEngine)
  }

  /// What a part uses now, under its sign.
  func value(of part: VoicePart) -> String {
    switch part {
    case .hears: makerPick(.hears)?.title ?? "This \(ThisDevice.name)"
    case .thinks: thinksName
    case .speaks: makerPick(.speaks)?.title ?? talkVoice ?? "This \(ThisDevice.name)"
    case .turns: pageEngine != .realtime ? "By itself" : voiceTurns.mode == .smart ? "Smart" : "Simple"
    }
  }
}

/// Settings › Voice: hears you, thinks, speaks, takes turns, each with what it
/// uses now. Under them the picked one's choices, the key, and the calls. It
/// says only what the app really does.
struct VoiceSettingsView: View {
  var send: (HomeFeature.SettingsAction) -> Void
  /// A failed call's card: the Voice Provider page, or Your OpenAI Account
  /// under it, pushed on arrival.
  var opensPage: VoiceSettingsPage?
  /// What the page's store is first made with.
  private let server: OpenCodeServer?
  private let sessions: [OpenCodeSession]
  @State private var part: VoicePart
  @State private var showsProvider = false
  @State private var openedPage = false
  @Dependency(\.rhoVoice) private var rhoVoice
  @Environment(\.raiseToEar) private var raiseToEar
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.accessibilityReduceMotion) private var reducedMotion
  @State private var storeSlot = MadeOnce<StoreOf<VoiceSettingsFeature>>()

  init(
    server: OpenCodeServer? = nil, sessions: [OpenCodeSession] = [], opensPage: VoiceSettingsPage? = nil,
    part: VoicePart = .hears, send: @escaping (HomeFeature.SettingsAction) -> Void = { _ in }
  ) {
    self.send = send
    self.opensPage = opensPage
    self.server = server
    self.sessions = sessions
    _part = State(initialValue: part)
  }

  /// Made once for the page's lifetime: this `init` runs on every render of
  /// the page above, and a store built here opened its shared keys each time.
  private var store: StoreOf<VoiceSettingsFeature> {
    storeSlot.make {
      Store(initialState: VoiceSettingsFeature.State(server: server, sessions: sessions)) {
        VoiceSettingsFeature()
      }
    }
  }

  private var showsRaiseToTalk: Bool {
#if DEBUG
    if ProcessInfo.processInfo.environment["OPENCODE_LAB_RAISE_TO_TALK_SUPPORTED"] == "1" {
      return true
    }
#endif
    return raiseToEar.isSupported()
  }

  var body: some View {
    List {
      Section {
        VoicePartTabs(part: $part, value: store.state.value(of:))
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
      }
      switch part {
      case .hears: hearsSection
      case .thinks: thinksSection
      case .speaks: VoiceSpeaksSections(store: store, send: send)
      case .turns: VoiceTurnsSection(store: store, send: send)
      }
      keySection
      callsSection
    }
    .listSectionSpacing(.compact)
    .navigationTitle("Voice")
    .navigationBarTitleDisplayMode(.inline)
    .screenName("Settings › Voice")
    .task {
      store.send(.task)
      await rhoVoice.refresh()
    }
    // The server that brokers calls, asked again when it changes.
    .task(id: store.broker.server?.persistenceID) {
      guard store.broker.server != nil else { return }
      send(.checkServerVoiceSupport)
    }
    .onChange(of: store.keySource) { _, _ in
      store.send(.routeChanged)
    }
    .navigationDestination(isPresented: $showsProvider) {
      VoiceProviderDetailPage(store: store, send: send, opensAccount: opensPage == .account)
    }
    .onAppear {
      guard !openedPage, store.showsProviderRow, opensPage == .provider || opensPage == .account else { return }
      openedPage = true
      showsProvider = true
    }
  }

  private var hearsSection: some View {
    Section {
      if store.showsVoiceMakers {
        VoiceMakerList(part: .hears, store: store)
      } else {
        VoiceChoiceRow(title: "This \(ThisDevice.name)", note: "Free. Your words are written down on this \(ThisDevice.name).", isPicked: true)
          .accessibilityIdentifier("dictate-model-row")
      }
    } footer: {
      if let pick = store.state.makerPick(.hears) {
        Text("When you stop talking, \(pick.makerName) writes your words down, with the key on your computer. If it doesn’t answer, the words of this \(ThisDevice.name) stay.")
      } else {
        Text("That is the microphone in the message box. In a live talk the AI listens itself: \(store.thinksName).")
      }
    }
  }

  private var thinksSection: some View {
    Section {
      if store.offersFreeTalk {
        Button {
          store.send(.talkWaySelected(.free))
        } label: {
          VoiceChoiceRow(
            title: "Free, on This \(ThisDevice.name)", note: "Apple hears you and speaks; this chat’s own model answers. No key.",
            isPicked: store.talksFree
          )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(store.talksFree ? .isSelected : [])
        .accessibilityIdentifier("talk-way-free")
        if store.talksFree { CallWaitsNote(.talk) { send(.restartCall) } }
      }
      if store.showsProviderRow {
        VoiceProviderSettingsRow(store: store, send: send)
        CallWaitsNote(.provider) { send(.restartCall) }
      }
      if let current = store.pageEngine {
        ForEach(store.pickableEngines) { engine in
          let isPicked = engine == current && !store.talksFree
          Button {
            store.send(.talkWaySelected(.ownKey))
            store.send(.voiceEngineChanged(engine))
            send(.voiceEngineChanged(engine))
          } label: {
            VoiceChoiceRow(
              title: engine.title, note: engine == .grok ? "With your own \(engine.provider.name) key" : engine.provider.name, isPicked: isPicked
            )
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(isPicked ? .isSelected : [])
          .accessibilityIdentifier("voice-engine-\(engine.rawValue)")
          if isPicked { CallWaitsNote(.talk) { send(.restartCall) } }
        }
      }
      if store.showsDelegatorRow, store.pageEngine != .rhobearOmni {
        VoiceDelegatorSettingsRow(store: store, send: send)
        CallWaitsNote(.delegator) { send(.restartCall) }
      }
    } footer: {
      Text(store.talksFree ? "Rho talks with the voice you pick under Speaks." : store.keySource.footer)
    }
  }

  private var keySection: some View {
    Section {
      if store.keySource.isPhoneKey {
        keyRow
        if store.isEditingKey {
          // The key, revealed or about to be, out of every screenshot.
          VoiceKeyEditor(store: store).hidesFromScreenshots()
        }
      } else {
        NavigationLink {
          VoiceProviderAccountPage(store: store, send: send)
        } label: {
          LabeledContent("OpenAI", value: store.openAIKeyValue)
        }
        .accessibilityIdentifier("voice-keys-openai")
      }
      NavigationLink {
        ComputerKeyPage(kind: .google)
      } label: {
        LabeledContent("Google", value: store.googleKeyValue)
      }
      .accessibilityIdentifier("voice-keys-google")
      NavigationLink("Keys for Your Chats") { ComputerKeyPage(kind: .chats) }
        .accessibilityIdentifier("voice-keys-chats")
    } header: {
      Text("Keys for Live Talking")
    } footer: {
      Text("Only a live voice model needs one of these two. For your chats any provider works. A key you paste here is tested and stays on this \(ThisDevice.name).")
    }
  }

  private var callsSection: some View {
    Section {
      Toggle(
        "Enable Voice",
        isOn: Binding(
          get: { store.voiceModeEnabled },
          set: { on in
            withAnimation(Motion.layout.animation(on ? .enter : .exit, reduceMotion: reducedMotion)) {
              store.send(.voiceModeEnabledChanged(on))
              send(.voiceModeEnabledChanged(on))
            }
          }
        )
      )
      .accessibilityIdentifier("voice-enable-toggle")
      if store.voiceModeEnabled, showsRaiseToTalk {
        Toggle(
          "Raise to Talk",
          isOn: Binding(
            get: { store.raiseToTalk },
            set: {
              store.send(.raiseToTalkChanged($0))
              send(.raiseToTalkChanged($0))
            }
          )
        )
        .accessibilityHint("Raise your iPhone to your ear on a chat to start a call through the earpiece")
        .accessibilityIdentifier("voice-raise-to-talk")
      }
      if store.voiceModeEnabled {
        Picker(
          "Call Sounds",
          selection: Binding(get: { store.callSoundPack }, set: { store.send(.callSoundPackSelected($0)) })
        ) {
          ForEach(VoiceCallSoundPack.allCases) { pack in
            Text(pack.title).tag(pack)
          }
        }
        .accessibilityIdentifier("voice-call-sounds")
      }
      NavigationLink {
        VoiceCallLogList()
      } label: {
        Text("Call History")
      }
      .accessibilityIdentifier("diagnostics-history")
    } header: {
      Text("Calls")
    } footer: {
      if !store.offersFreeTalk, !store.ownKeyIsReady {
        Text("The wave comes into the message box once a voice can answer: see Keys for Live Talking above.")
      } else if store.voiceModeEnabled {
        Text("Tap the wave in the message box and talk.")
      } else {
        Text("Tapping the wave in the message box turns this on.")
      }
    }
  }

  private var keyRow: some View {
    Button {
      withAnimation(Motion.layout.animation(reduceMotion: reducedMotion)) {
        _ = store.send(.keyRowTapped)
      }
    } label: {
      Group {
        if dynamicTypeSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 4) {
            Text(store.keyRowTitle)
              .foregroundStyle(.primary)
            keyStatusAccessory
          }
        } else {
          HStack(spacing: 8) {
            Text(store.keyRowTitle)
              .foregroundStyle(.primary)
            Spacer(minLength: 8)
            keyStatusAccessory
          }
        }
      }
      .frame(minHeight: 28)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(store.keyRowTitle)
    .accessibilityValue(store.keyBadgeTitle)
    .accessibilityHint("Tap to edit your \(store.activeProvider.name) API key")
    .accessibilityIdentifier("voice-key-row")
  }

  private var keyStatusAccessory: some View {
    HStack(spacing: 6) {
      switch store.keyStatus {
      case .verified:
        Image(systemName: "checkmark.circle.fill")
          .font(.subheadline)
          .foregroundStyle(ThemePalette.done)
          .accessibilityHidden(true)
        Text("Verified")
          .foregroundStyle(.secondary)
      case .checking:
        ProgressView()
          .controlSize(.small)
        Text("Checking…")
          .foregroundStyle(.secondary)
      case .saved:
        Text("Saved")
          .foregroundStyle(.secondary)
      case .invalid:
        Image(systemName: "exclamationmark.circle.fill")
          .font(.subheadline)
          .foregroundStyle(ThemePalette.waiting)
          .accessibilityHidden(true)
        Text("Saved")
          .foregroundStyle(.secondary)
      case .missing:
        Text("Missing")
          .foregroundStyle(.secondary)
      case let .onServer(providerName):
        Text(providerName)
          .foregroundStyle(.secondary)
      }
      Image(systemName: "chevron.right")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.tertiary)
        .rotationEffect(.degrees(store.isEditingKey ? 90 : 0))
        .accessibilityHidden(true)
    }
  }
}
