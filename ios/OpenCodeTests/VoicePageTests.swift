import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Settings › Voice: the four parts of a talk and the key.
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
    let controller = ListenController(speech: SpeechClient(read: { _, voice, _ in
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
    initial.$voiceEngine.withLock { $0 = .grok }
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
    #expect(store.state.voiceEngine == .grok)
    #expect(store.state.googleKeyValue == "Add on Your Computer")
    await store.skipInFlightEffects(strict: false)
  }

  /// The page's one key field: calls move to the maker the key belongs to.
  @Test func aKeySaysWhoseItIs() async {
    let initial = VoiceSettingsFeature.State(server: nil)
    initial.$voiceEngine.withLock { $0 = .gptLive }
    initial.$openAIAPIKey.withLock { $0 = nil }
    initial.$xaiAPIKey.withLock { $0 = nil }
    defer {
      initial.$voiceEngine.withLock { $0 = .gptLive }
      initial.$openAIAPIKey.withLock { $0 = nil }
      initial.$xaiAPIKey.withLock { $0 = nil }
    }
    let store = TestStore(initialState: initial) { VoiceSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.apiKeyEdited("sk-one"))
    #expect(store.state.openAIAPIKey == "sk-one")
    await store.send(.apiKeyEdited("xai-two"))
#if APP_STORE
    #expect(store.state.keyVerificationError != nil)
    #expect(store.state.xaiAPIKey == nil)
    #expect(store.state.voiceEngine == .gptLive)
#else
    #expect(store.state.xaiAPIKey == "xai-two")
    #expect(store.state.voiceEngine == .grok)
#endif
    #expect(store.state.openAIAPIKey == "sk-one", "The other key stays")
    await store.send(.apiKeyEdited("sk-three"))
    #expect(store.state.voiceEngine == .gptLive)
    #expect(store.state.openAIAPIKey == "sk-three")
    await store.send(.apiKeyEdited("AIzaFour"))
    #expect(store.state.keyVerificationError == VoiceKeyOwner.google.refusal(onAccountPage: false))
    #expect(store.state.openAIAPIKey == "sk-three", "A Google key is not kept here")
    for (key, owner) in [("sk-ant-five", VoiceKeyOwner.anthropic), ("sk-or-v1-six", .openRouter)] {
      await store.send(.apiKeyEdited(key))
      #expect(store.state.keyVerificationError == owner.refusal(onAccountPage: false))
      #expect(store.state.openAIAPIKey == "sk-three", "Another maker's key never goes to OpenAI")
    }
    await store.skipInFlightEffects(strict: false)
  }

  @Test func turnsAndSpeedAreKept() async {
    let initial = VoiceSettingsFeature.State(server: nil)
    defer {
      initial.$voiceTurns.withLock { $0 = VoiceTurns() }
      initial.$listenSpeed.withLock { $0 = 1 }
    }
    let store = TestStore(initialState: initial) { VoiceSettingsFeature() }
    store.exhaustivity = .off(showSkippedAssertions: false)
    let turns = VoiceTurns(mode: .simple, pause: 1200, loudness: 70)
    await store.send(.turnsChanged(turns))
    await store.send(.listenSpeedPicked(1.5))
    #expect(store.state.voiceTurns == turns)
    #expect(store.state.listenSpeed == 1.5)
    #expect(VoiceTurns(rawValue: turns.rawValue) == turns)
  }

  @Test func simpleTurnsSendThePauseAndTheLoudness() {
    func sent(_ turns: VoiceTurns) -> RealtimeJSON? {
      RealtimeSessionConfig(instructions: "Be brief.", tools: [], turns: turns).sessionUpdate["session"]?["audio"]?["input"]?["turn_detection"]
    }
    let set = sent(VoiceTurns(mode: .simple, pause: 1200, loudness: 70))
    #expect(set?["type"] == .string("server_vad"))
    #expect(set?["silence_duration_ms"] == .number(1200))
    #expect(set?["threshold"] == .number(0.7))
    #expect(set?["interrupt_response"] == .bool(true), "Cutting in always works")
    let far = sent(VoiceTurns(mode: .simple, pause: 9000, loudness: 5))
    #expect(far?["silence_duration_ms"] == .number(2000))
    #expect(far?["threshold"] == .number(0.3))
  }
}
