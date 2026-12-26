import ComposableArchitecture
import SwiftUI

extension VoiceSettingsFeature.State {
  /// The API Keys row for OpenAI: this device's own key, wherever calls go now.
  var openAIKeyValue: String {
    guard hasOpenAIKey else { return "Add" }
    let engine = voiceEngine.provider == .openAI ? voiceEngine : .gptLive
    let isVerified = engine.hasVerifiedAPIKey(openAI: openAIAPIKey, xAI: nil, verifiedFingerprint: verifiedKeyFingerprint)
    return isVerified ? "Verified" : "Saved"
  }

  /// The API Keys row for Google, whose key lives on the computer.
  var googleKeyValue: String {
    guard let server = connectedServer, readiness.state(of: server, provider: .geminiLive) == .ready else {
      return "Add on Your Computer"
    }
    return "On \(server.friendlyName)"
  }
}

/// The four signs in the order a talk goes. Large text sets them two by two.
struct VoicePartTabs: View {
  @Binding var part: VoicePart
  let value: (VoicePart) -> String
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .title) private var signSize = 36.0

  var body: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4)
    LazyVGrid(columns: columns, spacing: 8) {
      ForEach(VoicePart.allCases) { tab($0) }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Parts of a talk")
  }

  private func tab(_ item: VoicePart) -> some View {
    let isPicked = item == part
    return Button {
      part = item
    } label: {
      VStack(spacing: 4) {
        Image(item.sign)
          .resizable()
          .scaledToFit()
          .frame(width: min(signSize, 56), height: min(signSize, 56))
          .foregroundStyle(isPicked ? ThemePalette.accent : Color.primary)
        Text(item.rawValue)
          .font(.footnote.weight(.semibold))
          .foregroundStyle(Color.primary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
        Text(value(item))
          .font(.caption)
          .foregroundStyle(Color.secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 4)
      .padding(.vertical, 12)
      .background(isPicked ? ThemePalette.accent.opacity(0.12) : Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22, style: .continuous))
      .contentShape(.rect(cornerRadius: 22, style: .continuous))
    }
    .openCodePressStyle()
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isPicked ? .isSelected : [])
    .accessibilityIdentifier("voice-part-\(item)")
  }
}

/// One of a list to pick from.
struct VoiceChoiceRow: View {
  let title: String
  var note: String?
  let isPicked: Bool

  var body: some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .foregroundStyle(Color.primary)
        if let note {
          Text(note)
            .font(.footnote)
            .foregroundStyle(Color.secondary)
        }
      }
      Spacer(minLength: 4)
      Image(systemName: "checkmark")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(ThemePalette.accent)
        .opacity(isPicked ? 1 : 0)
        .accessibilityHidden(true)
    }
    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
    .contentShape(.rect)
    .accessibilityElement(children: .combine)
  }
}

/// Speaks: the voice of a live talk, then the one that reads answers aloud and how fast.
struct VoiceSpeaksSections: View {
  let store: StoreOf<VoiceSettingsFeature>
  var send: (HomeFeature.SettingsAction) -> Void
  @Shared(.listenVoice) private var saved
  @Shared(.readsAnswersAloud) private var reads
  @State private var name: String?

  var body: some View {
    if store.pageEngine == .rhobearOmni {
      RhoVoiceSection(store: store, send: send)
    } else if let talkVoice = store.talkVoice {
      Section("In a live talk") {
        NavigationLink {
          CallVoicePicker(store: store, send: send)
        } label: {
          LabeledContent("Voice", value: talkVoice)
        }
        .accessibilityIdentifier("voice-picker-row")
        CallWaitsNote(.voice) { send(.restartCall) }
      }
    }
    Section {
      Toggle("Read Answers Aloud", isOn: Binding($reads))
        .accessibilityIdentifier("listen-reads-answers")
    } header: {
      if store.showsVoiceMakers {
        Text("Reading answers aloud")
      }
    } footer: {
      if !store.showsVoiceMakers {
        Text(readingFooter)
      }
    }
    if store.showsVoiceMakers {
      Section {
        VoiceMakerList(part: .speaks, store: store)
      } header: {
        Text("Who Reads")
      } footer: {
        Text(reads ? "Every finished answer in the chat you look at is read by itself, with the key on your computer. If the maker doesn’t answer, your \(ThisDevice.name) reads it and says so." : "Tap Listen under an answer to hear it read by the maker you pick here.")
      }
    }
    Section {
      NavigationLink {
        ListenVoicePicker()
      } label: {
        LabeledContent(store.showsVoiceMakers ? "This \(ThisDevice.name)’s Voice" : "This \(ThisDevice.name)", value: name ?? "Automatic")
      }
      .accessibilityIdentifier("listen-voice-row")
      VStack(alignment: .leading, spacing: 8) {
        Text("Speed")
        Picker("Speed", selection: Binding(get: { store.listenSpeed }, set: { store.send(.listenSpeedPicked($0)) })) {
          ForEach(ListenPlace.speeds, id: \.self) { Text("\($0.formatted())×").tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("listen-speed")
      }
      .padding(.vertical, 4)
    } header: {
      if store.showsVoiceMakers {
        Text("On This \(ThisDevice.name)")
      } else {
        Text("Reading answers aloud")
      }
    } footer: {
      if store.showsVoiceMakers {
        Text("Free, and the voice that reads an answer a maker doesn’t.")
      } else {
        Text(readingFooter)
      }
    }
    .task(id: saved) {
      name = saved.isEmpty ? nil : await ListenVoice.installed().first { $0.id == saved }?.name
    }
  }

  private var readingFooter: String {
    reads
      ? "Every finished answer in the chat you look at is read by itself. A tap on the speaker under it stops it. Free, your \(ThisDevice.name) already has the voices."
      : "Tap Listen under an answer to hear it. Free, your \(ThisDevice.name) already has the voices."
  }
}

/// The voices RHOBEAR lists for Omni, with the name its licence asks for.
private struct RhoVoiceSection: View {
  let store: StoreOf<VoiceSettingsFeature>
  var send: (HomeFeature.SettingsAction) -> Void
  @Shared(.rhoVoice) private var picked

  var body: some View {
    Section {
      Picker("Voice", selection: Binding(get: { store.state.pickedRhoVoice?.id ?? "" }, set: { id in $picked.withLock { $0 = id } })) {
        Text("Automatic").tag("")
        ForEach(store.rhoVoiceOffer?.voices ?? []) { Text($0.name).tag($0.id) }
      }
      .accessibilityIdentifier("rho-voice-picker")
      CallWaitsNote(.voice) { send(.restartCall) }
    } header: {
      Text("In a live talk")
    } footer: {
      if let credit = store.state.pickedRhoVoice?.credit { Text(credit) }
    }
  }
}

/// Takes turns: when your turn is over. Only Realtime takes a setting.
struct VoiceTurnsSection: View {
  let store: StoreOf<VoiceSettingsFeature>
  var send: (HomeFeature.SettingsAction) -> Void

  var body: some View {
    let turns = store.voiceTurns
    if store.pageEngine == .realtime {
      Section {
        mode(.smart, "Smart", "It hears if your sentence is finished")
        mode(.simple, "Simple", "A pause ends your turn")
        if turns.mode == .simple {
          slider(
            "How long a pause ends your turn", value: "\((Double(turns.pause) / 1000).formatted(.number.precision(.fractionLength(1)))) s",
            ends: ("Quick", "Patient"), at: turns.pause, in: VoiceTurns.pauses, step: 100
          ) { $0.pause = $1 }
          slider(
            "What counts as speech", value: (Double(turns.loudness) / 100).formatted(.percent.precision(.fractionLength(0))),
            ends: ("A whisper", "Noisy room"), at: turns.loudness, in: VoiceTurns.loudnesses, step: 5, note: "How sure it must be that you are talking."
          ) { $0.loudness = $1 }
          if !turns.isNormal {
            Button("Back to normal") { store.send(.turnsChanged(VoiceTurns(mode: .simple))) }
              .accessibilityIdentifier("voice-turns-normal")
          }
        }
        CallWaitsNote(.turns) { send(.restartCall) }
      } footer: {
        if turns.mode == .smart {
          Text("It listens to how you say it. A thinking pause does not end your turn, a finished sentence does. You can cut in at any time. Your next talk starts with this.")
        } else {
          Text("You can cut in at any time. Your next talk starts with this.")
        }
      }
    } else {
      Section {
        VStack(alignment: .leading, spacing: 2) {
          Text("By itself")
          Text("\(store.thinksName) hears by itself when you have finished. There is nothing to set.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        if store.pageEngine == .gptLive {
          Button("Set it myself, with Realtime") {
            store.send(.voiceEngineChanged(.realtime))
            send(.voiceEngineChanged(.realtime))
          }
          .accessibilityIdentifier("voice-turns-realtime")
        }
      }
    }
  }

  private func mode(_ mode: VoiceTurns.Mode, _ title: String, _ note: String) -> some View {
    let isPicked = store.voiceTurns.mode == mode
    return Button {
      change { $0.mode = mode }
    } label: {
      VoiceChoiceRow(title: title, note: note, isPicked: isPicked)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isPicked ? .isSelected : [])
    .accessibilityIdentifier("voice-turns-\(mode.rawValue)")
  }

  private func slider(
    _ title: String, value: String, ends: (String, String), at: Int, in range: ClosedRange<Int>, step: Int, note: String? = nil,
    set: @escaping (inout VoiceTurns, Int) -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      LabeledContent(title, value: value)
      Slider(
        value: Binding(get: { Double(at) }, set: { at in change { set(&$0, Int(at.rounded())) } }),
        in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step)
      ) {
        Text(title)
      }
      .accessibilityValue(value)
      HStack {
        Text(ends.0)
        Spacer()
        Text(ends.1)
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
      .accessibilityHidden(true)
      if let note {
        Text(note)
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 4)
  }

  private func change(_ change: (inout VoiceTurns) -> Void) {
    var turns = store.voiceTurns
    change(&turns)
    store.send(.turnsChanged(turns))
  }
}

/// Whose key a pasted text is, told by how it starts.
nonisolated enum VoiceKeyOwner: Equatable {
  case openAI, xAI, google
  /// A chat provider's key, which also starts with "sk-" and has no voice here.
  case anthropic, openRouter

  init?(key: String) {
    if key.hasPrefix("sk-ant-") { self = .anthropic } else if key.hasPrefix("sk-or-") { self = .openRouter } else if key.hasPrefix("sk-") { self = .openAI } else if key.hasPrefix("xai-") { self = .xAI } else if key.hasPrefix("AIza") { self = .google } else { return nil }
  }

  /// The model calls move to with this key.
  var engine: VoiceEngine? {
    switch self {
    case .openAI: .gptLive
    case .xAI: .grok
    case .google, .anthropic, .openRouter: nil
    }
  }

  /// Why this key can't be used here. It is not kept and goes to nobody.
  func refusal(onAccountPage: Bool) -> String? {
    switch self {
    case .openAI: nil
    case .google: "That is a Google key. Google talks run through your computer: add the key there."
    case .anthropic: "That is an Anthropic key. Voice needs an OpenAI key."
    case .openRouter: "That is an OpenRouter key. Voice needs an OpenAI key."
    case .xAI: onAccountPage || !VoiceProvider.callable.contains(.xAI) ? "That is an xAI key. This one needs an OpenAI key." : nil
    }
  }
}

/// How to add a provider's key on the computer, where OpenRho keeps the keys chats and Google's voice use.
struct ComputerKeyPage: View {
  enum Kind {
    case chats, google
  }

  let kind: Kind

  private var steps: [String] {
    [
      "On your computer, open OpenRho’s Settings, then Providers.",
      kind == .google
        ? "Choose Google and paste your key from aistudio.google.com."
        : "Choose any provider, such as Anthropic, OpenRouter or DeepInfra, and paste its key.",
      kind == .google
        ? "Come back here: Google says On and your computer’s name."
        : "Its models are in this \(ThisDevice.name)’s model list right away.",
    ]
  }

  var body: some View {
    List {
      Section {
        Image("ProvidersOnComputer")
          .resizable()
          .scaledToFit()
          .clipShape(.rect(cornerRadius: 12, style: .continuous))
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
          .accessibilityLabel("The Providers page in OpenRho’s Settings on a computer")
      }
      Section {
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
          Label {
            Text(step)
          } icon: {
            Image(systemName: "\(index + 1).circle.fill")
              .foregroundStyle(.tint)
          }
        }
      }
    }
    .listSectionSpacing(.compact)
    .navigationTitle(kind == .google ? "Google’s Key" : "Keys for Your Chats")
    .navigationBarTitleDisplayMode(.inline)
    .screenName(kind == .google ? "Settings › Voice › Google’s Key" : "Settings › Voice › Keys for Your Chats")
  }
}

/// Settings › Voice › Read Aloud › Voice: a tap picks a voice and plays it.
struct ListenVoicePicker: View {
  @Shared(.listenVoice) private var saved
  @State private var voices: [ListenVoice] = []
  @State private var controller: ListenController = {
    @Dependency(\.listen) var listen
    return listen.controller()
  }()

  private static let sampleID = "listen-voice-sample"

  var body: some View {
    List {
      Section {
        row(id: "", name: "Automatic", detail: "The voice iOS uses for your language")
        ForEach(voices) { row(id: $0.id, name: $0.name, detail: $0.detail()) }
      } footer: {
        Text("For a more natural voice, open the Settings app, then Accessibility, Read & Speak, Voices, and download a Premium or Enhanced one. It is free and shows up here. Settings, Models on this \(ThisDevice.name), has one more: \(PhoneVoice.name), for English.")
      }
    }
    .listSectionSpacing(.compact)
    .navigationTitle("Read Aloud")
    .navigationBarTitleDisplayMode(.inline)
    .screenName("Settings › Voice › Read Aloud")
    .task { voices = await ListenVoice.installed() }
    .onDisappear { controller.stop() }
  }

  private func row(id: String, name: String, detail: String) -> some View {
    // A pick with no sound says why, in its own row.
    let detail = (saved == id ? controller.note(for: Self.sampleID) : nil) ?? detail
    return Button {
      $saved.withLock { $0 = id }
      controller.stop()
      controller.toggle(entryID: Self.sampleID, text: "Hi, I’m Rho. This is how I read your answers.")
    } label: {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(name)
            .foregroundStyle(Color.primary)
          if !detail.isEmpty {
            Text(detail)
              .font(.footnote)
              .foregroundStyle(Color.secondary)
          }
        }
        Spacer(minLength: 4)
        Image(systemName: "checkmark")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(ThemePalette.accent)
          .opacity(saved == id ? 1 : 0)
          .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityHint("Picks this voice and plays a sample")
    .accessibilityAddTraits(saved == id ? .isSelected : [])
  }
}
