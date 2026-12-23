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

/// Settings › Voice, Read Aloud: the voice Listen reads replies with.
struct VoiceReadAloudSection: View {
  @Shared(.listenVoice) private var saved
  @Shared(.readsAnswersAloud) private var reads
  @State private var name: String?

  var body: some View {
    Section {
      Toggle("Read Answers Aloud", isOn: Binding($reads))
        .accessibilityIdentifier("listen-reads-answers")
      NavigationLink {
        ListenVoicePicker()
      } label: {
        LabeledContent("Voice", value: name ?? "Automatic")
      }
      .accessibilityIdentifier("listen-voice-row")
    } header: {
      Label("Read Aloud", systemImage: "speaker.wave.2.fill")
    } footer: {
      Text(reads ? "Every finished answer in the session you look at is read by itself. A tap on the speaker under it stops it. These are \(ThisDevice.name) voices: free, no key." : "Tap Listen under an answer to hear it. These are \(ThisDevice.name) voices: free, no key.")
    }
    .task(id: saved) {
      name = saved.isEmpty ? nil : await ListenVoice.installed().first { $0.id == saved }?.name
    }
  }
}

/// Settings › Voice, Dictate: what turns speech into words in the message box.
struct VoiceDictateSection: View {
  var body: some View {
    Section {
      LabeledContent("Model", value: "Apple, on This \(ThisDevice.name)")
        .accessibilityIdentifier("dictate-model-row")
    } header: {
      Label("Dictate", systemImage: "mic.fill")
    } footer: {
      Text("The microphone writes what you say into the message box. Your voice stays on this \(ThisDevice.name).")
    }
  }
}

/// One way to talk, picked by a tap.
struct VoiceWayRow: View {
  let title: String
  let detail: String
  let isSelected: Bool
  let onSelect: () -> Void
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
          Text(detail)
            .font(.footnote)
            .foregroundStyle(Color.secondary)
        }
        Spacer(minLength: 4)
        Image(systemName: "checkmark")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Color.accentColor)
          .opacity(isSelected ? 1 : 0)
          .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

/// Settings › Voice, the keys a live voice model needs: OpenAI's on this device, Google's on the computer.
/// Chats take every provider's, on the computer, and the last row says how.
struct VoiceKeysSection: View {
  let store: StoreOf<VoiceSettingsFeature>
  var send: (HomeFeature.SettingsAction) -> Void

  var body: some View {
    Section {
      NavigationLink {
        VoiceProviderAccountPage(store: store, send: send)
      } label: {
        LabeledContent("OpenAI", value: store.openAIKeyValue)
      }
      .accessibilityIdentifier("voice-keys-openai")
      NavigationLink {
        ComputerKeyPage(kind: .google)
      } label: {
        LabeledContent("Google", value: store.googleKeyValue)
      }
      .accessibilityIdentifier("voice-keys-google")
      NavigationLink("Keys for Your Chats") { ComputerKeyPage(kind: .chats) }
        .accessibilityIdentifier("voice-keys-chats")
    } header: {
      Label("Keys for Live Talking", systemImage: "key.fill")
    } footer: {
      Text("Only a live voice model needs one of these two. For your chats any provider works.")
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
        Text("For a more natural voice, open the Settings app, then Accessibility, Read & Speak, Voices, and download a Premium or Enhanced one. It is free and shows up here.")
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
          .foregroundStyle(Color.accentColor)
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
