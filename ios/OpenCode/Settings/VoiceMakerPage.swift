import ComposableArchitecture
import SwiftUI

/// Settings › Voice › Hears or Speaks: free on this phone, then the
/// makers the computer lists with a key, and Add Another closed under them.
struct VoiceMakerList: View {
  let part: VoiceMakerPart
  let store: StoreOf<VoiceSettingsFeature>

  private var pick: VoiceMakerPick? { store.state.makerPick(part) }
  private var makers: VoiceMakersAnswer { store.makersAnswer }

  var body: some View {
    freeRow
    ForEach(makers.ready(part)) { maker in
      makerRow(maker)
    }
    if !makers.needingAKey(part).isEmpty {
      addAnother
    }
  }

  private var freeRow: some View {
    Button {
      store.send(.makerChoiceCleared(part))
    } label: {
      VoiceChoiceRow(title: "This \(ThisDevice.name)", note: freeNote, isPicked: pick == nil)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(pick == nil ? .isSelected : [])
    .accessibilityIdentifier("voice-maker-free-\(part.rawValue)")
  }

  private var freeNote: String {
    switch part {
    case .hears: "Free. Your words are written down on this \(ThisDevice.name)."
    case .speaks: "Free. Your \(ThisDevice.name) already has the voices."
    }
  }

  private func makerRow(_ maker: VoiceMaker) -> some View {
    let isPicked = pick?.maker == maker.id
    return NavigationLink {
      VoiceMakerModelsPage(part: part, maker: maker, store: store)
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 8) {
          Text(maker.name)
            .foregroundStyle(Color.primary)
          Spacer(minLength: 4)
          if isPicked {
            Image(systemName: "checkmark")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(ThemePalette.accent)
              .accessibilityHidden(true)
          }
        }
        Text(isPicked ? (pick?.title ?? maker.name) : (maker.ownAddress ? "Your own address" : "On your computer"))
          .font(.footnote)
          .foregroundStyle(Color.secondary)
      }
      .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
    }
    .accessibilityAddTraits(isPicked ? .isSelected : [])
    .accessibilityIdentifier("voice-maker-\(maker.id)")
  }

  private var addAnother: some View {
    DisclosureGroup {
      ForEach(makers.needingAKey(part)) { maker in
        NavigationLink {
          ComputerKeyPage(kind: .chats)
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(maker.name)
              .foregroundStyle(Color.primary)
            Text(maker.problem?.sentence ?? "Needs a key on your computer")
              .font(.footnote)
              .foregroundStyle(Color.secondary)
          }
          .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        }
        .accessibilityIdentifier("voice-maker-key-\(maker.id)")
        if let address = maker.keyUrl {
          Button("Make a Key at \(maker.name)") {
            store.send(.makerKeyPageOpened(address))
          }
          .accessibilityIdentifier("voice-maker-get-\(maker.id)")
        }
      }
    } label: {
      Text("Add Another")
        .foregroundStyle(Color.primary)
    }
    .accessibilityIdentifier("voice-maker-add-\(part.rawValue)")
  }
}

/// Settings › Voice › a maker: what it offers, live from its own list.
struct VoiceMakerModelsPage: View {
  let part: VoiceMakerPart
  let maker: VoiceMaker
  let store: StoreOf<VoiceSettingsFeature>

  var body: some View {
    List {
      Section {
        switch store.makerModels[maker.id] {
        case nil:
          LoadingRows(count: 4, label: "Asking \(maker.name)")
          .accessibilityIdentifier("voice-maker-models-asking")
        case .noAnswer?:
          VStack(alignment: .leading, spacing: 8) {
            Text("\(maker.name) didn’t answer.")
            Button("Try Again") {
              store.send(.makerModelsAsked(maker.id))
            }
            .accessibilityIdentifier("voice-maker-models-again")
          }
        case .noRoute?:
          Text("Update OpenRho on your computer to see what \(maker.name) offers.")
        case let .listed(models)?:
          rows(models)
        }
      } footer: {
        Text(part == .speaks
          ? "Picking a model, then a voice, is how \(maker.name) reads your answers."
          : "Picking a model is how \(maker.name) writes your words down.")
      }
    }
    .listSectionSpacing(.compact)
    .navigationTitle(maker.name)
    .navigationBarTitleDisplayMode(.inline)
    .task {
      store.send(.makerModelsAsked(maker.id))
    }
  }

  /// It names none itself, as one's own address may: the person does.
  @ViewBuilder
  private var typedModel: some View {
    let picked = store.state.makerPick(part).flatMap { $0.maker == maker.id ? $0 : nil }
    Text("\(maker.name) names no models. Type the one you want.")
      .foregroundStyle(.secondary)
    TypedNameRow(title: "Model", name: picked?.model ?? "") { name in
      store.send(.makerChoiceMade(part: part, VoiceMakerPick(
        maker: maker.id, makerName: maker.name, model: name, modelName: name, voice: picked?.voice, voiceName: picked?.voiceName
      )))
    }
    .accessibilityIdentifier("voice-maker-type-model")
    if part == .speaks, let picked {
      NavigationLink("Voice") {
        VoiceMakerVoicesPage(
          maker: maker,
          model: VoiceSpeechModel(id: picked.model, name: picked.modelName, price: nil, voices: nil, maxCharacters: nil, instructions: false),
          store: store
        )
      }
    }
  }

  @ViewBuilder
  private func rows(_ models: VoiceMakerModels) -> some View {
    switch part {
    case .speaks:
      if models.speech.isEmpty {
        typedModel
      } else {
        ForEach(models.speech) { model in
          NavigationLink {
            VoiceMakerVoicesPage(maker: maker, model: model, store: store)
          } label: {
            VoiceModelRow(title: model.name, note: [model.voicesNote, model.price?.text(maker: maker.name)].compactMap { $0 }.joined(separator: " · "))
          }
          .accessibilityIdentifier("voice-maker-model-\(model.id)")
        }
      }
    case .hears:
      if models.transcription.isEmpty {
        typedModel
      } else {
        ForEach(models.transcription) { model in
          Button {
            store.send(.makerChoiceMade(part: .hears, VoiceMakerPick(
              maker: maker.id, makerName: maker.name, model: model.id, modelName: model.name
            )))
          } label: {
            VoiceChoiceRow(
              title: model.name,
              note: model.price?.text(maker: maker.name),
              isPicked: store.state.makerPick(.hears)?.model == model.id
            )
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(store.state.makerPick(.hears)?.model == model.id ? .isSelected : [])
          .accessibilityIdentifier("voice-maker-model-\(model.id)")
        }
      }
    }
  }
}

/// A name typed where the maker lists none.
private struct TypedNameRow: View {
  let title: String
  @State var name: String
  var pick: (String) -> Void

  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    HStack {
      TextField(title, text: $name)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.done)
        .onSubmit { if !trimmed.isEmpty { pick(trimmed) } }
      Button("Use") { pick(trimmed) }
        .buttonStyle(.borderless)
        .disabled(trimmed.isEmpty)
    }
  }
}

/// One drawn character for each voice of ours. Another maker's voice with the same name is somebody else.
func voiceFace(maker: String, voice: String) -> String? {
  let ours = ["alba", "michael", "fantine", "june", "rowan", "wren", "cal", "otis", "rhett"]
  guard maker == "rhobear", ours.contains(voice) else { return nil }
  return "VoiceFace\(voice.capitalized)"
}

/// Settings › Voice › a model's voices: a tap picks one, its play button speaks
/// one short sentence through the computer.
struct VoiceMakerVoicesPage: View {
  let maker: VoiceMaker
  let model: VoiceSpeechModel
  let store: StoreOf<VoiceSettingsFeature>
  @State private var search = ""

  private var answer: VoiceMakerVoicesAnswer? { store.makerVoices[VoiceMakerSample.key(maker: maker.id, model: model.id, voice: "")] }

  private var voices: [VoiceMakerVoice] {
    let all = answer?.voices ?? []
    let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !needle.isEmpty else { return all }
    return all.filter {
      $0.name.localizedCaseInsensitiveContains(needle) || ($0.about ?? "").localizedCaseInsensitiveContains(needle)
        || ($0.language ?? "").localizedCaseInsensitiveContains(needle)
    }
  }

  var body: some View {
    List {
      if let error = store.makerSampleError {
        Section {
          Label(error, systemImage: "exclamationmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(ThemePalette.stopped)
            .accessibilityIdentifier("voice-maker-sample-error")
        }
      }
      Section {
        Button {
          pick(nil)
        } label: {
          VoiceChoiceRow(title: "Whatever It Picks", note: "The maker chooses the voice", isPicked: isPicked(nil))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked(nil) ? .isSelected : [])
        .accessibilityIdentifier("voice-maker-voice-any")
        if case let .listed(all)? = answer {
          if all.isEmpty {
            TypedNameRow(title: "Voice Name", name: store.state.makerPick(.speaks)?.voice ?? "") { name in
              pick(VoiceMakerVoice(id: name, name: name))
            }
            .accessibilityIdentifier("voice-maker-type-voice")
          }
          ForEach(voices) { voice in
            row(voice)
          }
        } else if answer == nil {
          LoadingRows(count: 4, label: "Asking \(maker.name)")
        } else {
          Text("\(maker.name) didn’t answer.")
          Button("Try Again") {
            store.send(.makerVoicesAsked(maker: maker.id, model: model.id))
          }
        }
      } footer: {
        if voices.contains(where: { $0.sample == nil }) {
          Text("A play button plays one sentence, about \(VoiceMakerWire.sampleCharacters) characters, on your credit at \(maker.name).")
        }
      }
    }
    .listSectionSpacing(.compact)
    .navigationTitle("Voice")
    .navigationBarTitleDisplayMode(.inline)
    .searchable(text: $search, prompt: "Search Voices")
    .task {
      store.send(.makerVoicesAsked(maker: maker.id, model: model.id))
    }
    .onDisappear {
      store.send(.makerSampleStopped)
    }
  }

  private func isPicked(_ voice: VoiceMakerVoice?) -> Bool {
    guard let pick = store.state.makerPick(.speaks), pick.maker == maker.id, pick.model == model.id else { return false }
    return pick.voice == voice?.id
  }

  private func pick(_ voice: VoiceMakerVoice?) {
    store.send(.makerChoiceMade(part: .speaks, VoiceMakerPick(
      maker: maker.id, makerName: maker.name, model: model.id, modelName: model.name,
      voice: voice?.id, voiceName: voice?.name
    )))
  }

  private func row(_ voice: VoiceMakerVoice) -> some View {
    let key = VoiceMakerSample.key(maker: maker.id, model: model.id, voice: voice.id)
    let isPlaying = store.previewingMakerVoice == key
    return HStack(spacing: 8) {
      Button {
        pick(voice)
      } label: {
        HStack(spacing: 10) {
          if let face = voiceFace(maker: maker.id, voice: voice.id) {
            Image(face)
              .resizable()
              .frame(width: 28, height: 28)
              .clipShape(Circle())
              .accessibilityHidden(true)
          }
          VStack(alignment: .leading, spacing: 2) {
            Text(voice.name)
              .foregroundStyle(Color.primary)
            if let detail = voice.detail {
              Text(detail)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
            }
          }
          Spacer(minLength: 4)
          Image(systemName: "checkmark")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ThemePalette.accent)
            .opacity(isPicked(voice) ? 1 : 0)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isPicked(voice) ? .isSelected : [])
      .accessibilityIdentifier("voice-maker-voice-\(voice.id)")

      Button {
        store.send(.makerSampleTapped(maker: maker, model: model.id, voice: voice))
      } label: {
        ZStack {
          Circle()
            .fill(isPlaying ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06))
            .frame(width: 28, height: 28)
          Image(systemName: isPlaying ? "stop.fill" : "play.fill")
            .font(.system(size: 10.5, weight: .bold))
            .offset(x: isPlaying ? 0 : 0.75)
            .foregroundStyle(isPlaying ? Color.accentColor : Color.secondary)
        }
        .frame(width: 44, height: 44)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .padding(.vertical, -8)
      .padding(.trailing, -8)
      .accessibilityLabel(isPlaying ? "Stop \(voice.name)" : "Play \(voice.name)")
      .accessibilityValue(isPlaying ? "Playing" : "")
      .accessibilityHint(voice.sample == nil ? "Plays one sentence on your credit at \(maker.name)" : "")
      .accessibilityIdentifier("voice-maker-play-\(voice.id)")
    }
  }
}

/// One model's name and what it costs.
private struct VoiceModelRow: View {
  let title: String
  var note: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title)
        .foregroundStyle(Color.primary)
      if let note, !note.isEmpty {
        Text(note)
          .font(.footnote)
          .foregroundStyle(Color.secondary)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
  }
}
