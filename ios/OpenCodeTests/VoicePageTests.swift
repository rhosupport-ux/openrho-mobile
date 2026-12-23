import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Settings › Voice's Read Aloud and API Keys.
@MainActor
@Suite(.serialized)
struct VoicePageTests {
  @Test func readAloudListsTheLanguagesVoicesBestFirst() {
    let voices = [
      ListenVoice(id: "a", name: "Samantha", language: "en-US"),
      ListenVoice(id: "b", name: "Thomas", language: "fr-FR", quality: .premium),
      ListenVoice(id: "c", name: "Daniel", language: "en-GB"),
      ListenVoice(id: "d", name: "Zoe", language: "en-US", quality: .premium),
      ListenVoice(id: "e", name: "Evan", language: "en-US", quality: .enhanced),
    ]
    #expect(ListenVoice.speaking("en-AU", of: voices).map(\.id) == ["d", "e", "c", "a"])
    #expect(ListenVoice.speaking("fr", of: voices).map(\.id) == ["b"])
    #expect(ListenVoice.speaking("ja-JP", of: voices).isEmpty)
    #expect(voices[3].detail(locale: Locale(identifier: "en_US")) == "United States · Premium")
    #expect(voices[2].detail(locale: Locale(identifier: "en_US")) == "United Kingdom")
  }

  @Test func listenReadsWithThePickedVoice() {
    @Shared(.listenVoice) var picked
    defer { $picked.withLock { $0 = "" } }
    let voices = LockIsolated<[String]>([])
    let controller = ListenController(speech: SpeechClient(read: { _, voice in
      voices.withValue { $0.append(voice) }
      return SpeechClient.Reading(events: AsyncThrowingStream { _ in }, pause: {}, resume: {})
    }))
    controller.toggle(entryID: "one", text: "Done.")
    $picked.withLock { $0 = "com.example.voice" }
    controller.toggle(entryID: "two", text: "Done.")
    #expect(voices.value == ["", "com.example.voice"])
    controller.stop()
  }

  /// Your OpenAI Account edits OpenAI's key even while calls use a model that has none.
  @Test func theAccountPageSavesTheKeyWhateverModelIsPicked() async {
    let initial = VoiceSettingsFeature.State(server: nil)
    initial.$voiceEngine.withLock { $0 = .rhobearOmni }
    defer {
      initial.$voiceEngine.withLock { $0 = .gptLive }
      initial.$openAIAPIKey.withLock { $0 = nil }
    }
    let store = TestStore(initialState: initial) { VoiceSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    #expect(store.state.openAIKeyValue == "Add")
    await store.send(.openAIAccountShown(true)) { $0.showsOpenAIAccount = true }
    await store.send(.apiKeyEdited(" sk-mine "))
    #expect(store.state.openAIAPIKey == "sk-mine")
    #expect(store.state.activeAPIKey == "sk-mine")
    #expect(store.state.openAIKeyValue == "Saved")
    await store.send(.openAIAccountShown(false)) { $0.showsOpenAIAccount = false }
    #expect(store.state.voiceEngine == .rhobearOmni)
    #expect(store.state.googleKeyValue == "Add on Your Computer")
    await store.skipInFlightEffects(strict: false)
  }
}
