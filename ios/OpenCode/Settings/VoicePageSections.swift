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

/// Settings › Voice, API Keys: OpenAI's on this device, Google's on the computer.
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
      LabeledContent("Google", value: store.googleKeyValue)
        .accessibilityIdentifier("voice-keys-google")
    } header: {
      Label("API Keys", systemImage: "key.fill")
    } footer: {
      Text("Talk needs one of these. An OpenAI key stays in this \(ThisDevice.name)’s keychain and goes only to OpenAI.")
    }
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
        Text("Download more voices in the Settings app, under Accessibility.")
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
