// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
// The App Store build's gates (docs/releasing.md#app-store-build). Runs only in a
// build made with APP_STORE=1; the binary's strings are scripts/app-store-check.sh's.
#if APP_STORE
import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

@MainActor
@Suite(.serialized)
struct AppStoreBuildTests {
  @Test func reviewInstallsNeverCountAsTestFlight() {
    #expect(!InternalBuild.isTestFlight)
    #expect(InternalBuild.isEnabled == InternalBuild.isDebug)
  }

  @Test func developerModeAndTuningStayOff() {
    #expect(!DeveloperMode.isEnabled)
    #expect(!TuningAccess.isAvailable)
    #expect(VoiceDelegator.developerTools.isEmpty)
    #expect(!VoiceDelegator.callMemoryEnabled && VoiceDelegator.callMemoryTools.isEmpty)
    #expect(!VoiceDelegator.instructions.contains("screenshot"))
  }

  @Test func everyExperimentIsOff() {
    for feature in ExperimentalGroup.allCases.flatMap(\.features) {
      #expect(!feature.isActive(true), "\(feature.rawValue)")
      #expect(!ExperimentalFeatures.liveValue(feature), "\(feature.rawValue)")
    }
  }

  @Test func whatLeftThePageIsInTheStoreToo() {
    #expect(ExperimentalFeature.agentSelection.isActive(false) && ExperimentalFeatures.liveValue(.agentSelection))
    #expect(ExperimentalFeature.soundEffects.isActive(true) && !ExperimentalFeature.soundEffects.isActive(false))
  }

  @Test func linksOpenOutsideTheApp() throws {
    let url = try #require(URL(string: "https://example.com/page"))
    #expect(BrowserLinkPolicy.route(url, inAppBrowser: true) == .system)
  }

  @Test func whatsNewIsEmpty() {
    #expect(WhatsNewEntry.all.isEmpty)
    #expect(!WhatsNewFeature.State().showsButton)
  }

  @Test func theScreenIsNeverOfferedToAgents() {
    #expect(!ClientTool.allCases.map(\.rawValue).contains("voice_request_screen"))
  }

  /// Grok isn't offered here: whatever pick an earlier build left, it runs as
  /// GPT-Live, on a server or on this iPhone's OpenAI key.
  @Test func grokNeverRuns() {
    for engine in VoiceEngine.allCases {
      for support in [ServerVoiceSupport.unknown, .checking, .supported, .unsupported] {
        for provider in ServerVoiceProvider.allCases {
          for serverVoiceEnabled in [false, true] {
            let route = VoiceRoute.resolve(
              selectedEngine: engine, serverVoiceEnabled: serverVoiceEnabled, serverVoiceProvider: provider,
              serverVoiceSupport: support, hasOpenAIKey: true, hasXAIKey: true
            )
            #expect(route.engine != .grok)
            #expect((route == .server(.rhobearOmni)) == (engine == .rhobearOmni))
            if !serverVoiceEnabled, engine != .rhobearOmni {
              #expect(route == .phoneKey(engine == .realtime ? .realtime : .gptLive))
            }
          }
        }
      }
    }
    #expect(VoiceProvider.callable == [.openAI])
  }

  /// With that pick, a computer that offers GPT-Live is ready to call, not short of a key.
  @Test func aLeftoverGrokPickFindsAComputersGPTLive() {
    let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "opencode", password: "secret", name: "My Mac")
    let readiness = VoiceReadiness(
      answers: [server.persistenceID: .listed([ServerVoiceModel(model: "gpt-live-1", provider: "openai", available: true)])],
      support: [server.persistenceID: .supported],
      engine: .grok
    )
    #expect(readiness.state(of: server) == .ready)
  }

  /// A Grok pick an earlier build left calls OpenAI with OpenAI's key, never xAI's.
  @Test func aLeftoverGrokPickCallsWithTheOpenAIKey() async {
    @Shared(.voiceEngine) var voiceEngine = .gptLive
    @Shared(.voiceServerChoice) var voiceServer
    @Shared(.voiceAIConsent(.openAI)) var consent
    let before = (voiceEngine, voiceServer, consent)
    let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "opencode", password: "secret", name: "My Mac")
    let session = OpenCodeSession(id: "ses_grok", title: "Voice", projectID: "proj_1", directory: "/tmp/app", updatedAt: .distantPast)
    let started = LockIsolated<[(key: String, engine: VoiceEngine?)]>([])
    let store = TestStore(initialState: VoiceFeature.State(server: server, session: session)) {
      VoiceFeature()
    } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.realtimePreflight.verify = { key, _ in #expect(key == "sk-openai") }
      $0.voiceCall.start = { key, config in
        started.withValue { $0.append((key: key, engine: config.engine)) }
        return .finished()
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    defer {
      $voiceEngine.withLock { $0 = before.0 }
      $voiceServer.withLock { $0 = before.1 }
      $consent.withLock { $0 = before.2 }
      store.state.$apiKey.withLock { $0 = nil }
      store.state.$xaiAPIKey.withLock { $0 = nil }
    }
    $voiceEngine.withLock { $0 = .grok }
    $voiceServer.withLock { $0 = .phone }
    $consent.withLock { $0 = true }
    store.state.$apiKey.withLock { $0 = "sk-openai" }
    store.state.$xaiAPIKey.withLock { $0 = "xai-old" }
    await store.send(.start)
    await store.receive(\.callEnded)
    #expect(started.value.map { $0.key } == ["sk-openai"])
    #expect(started.value.map { $0.engine } == [.gptLive])
  }

  /// The sheet is answered once for every later call, so it names both ways a
  /// call to OpenAI can take, and Google's only one.
  @Test func theConsentNamesEveryWayTheAudioCanTake() {
    let openAI = VoiceAIConsentSheet.way(.openAI)
    #expect(openAI.contains("straight from this") && openAI.contains("through OpenRho on your computer"))
    #expect(!openAI.contains("if your key"))
    #expect(!VoiceAIConsentSheet.way(.geminiLive).contains("straight"))
    #expect(!VoiceAIConsentSheet.way(.rhobear).contains("computer"))
  }

  /// Starting the app corrects a leftover Grok pick, and keeps This iPhone picked.
  @Test func startingTheAppKeepsThisIPhonePicked() async {
    @Shared(.voiceEngine) var voiceEngine = .gptLive
    @Shared(.voiceServerChoice) var voiceServer
    let before = (voiceEngine, voiceServer)
    defer {
      $voiceEngine.withLock { $0 = before.0 }
      $voiceServer.withLock { $0 = before.1 }
    }
    $voiceEngine.withLock { $0 = .grok }
    $voiceServer.withLock { $0 = .phone }
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
      $0.keychainStorage = .inMemory()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.task)
    #expect(voiceEngine == .gptLive)
    #expect(voiceServer == .phone)
  }

  @Test func thisIPhonesKeyTakesCallsWhenPicked() {
    let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "opencode", password: "secret", name: "My Mac")
    let pick = VoicePick.resolve(
      choice: .phone, provider: .openAI, connected: server, saved: [server],
      readiness: VoiceReadiness(hasPhoneKey: true)
    )
    #expect(pick.place == .phone)
  }

  @Test func aCallWithoutAKeyOpensTheKeyPage() {
    let diagnosis = VoiceCallDiagnosis.diagnose(
      message: VoiceRoute.Reason.missingPhoneKey(.gptLive).message,
      route: .unavailable(.missingPhoneKey(.gptLive)), place: nil
    )
    #expect(diagnosis.fix == .setUpOnIPhone)
    #expect(diagnosis.sentence == "Add your OpenAI API key to call from this iPhone.")
    #expect(VoiceCallFix.setUpPage(diagnosed: true) == .account)
  }

  /// The first call waits on the sheet; Continue records it and the call
  /// goes through the server, with no key from the phone.
  @Test func theFirstCallAsksThenGoesThroughTheServer() async {
    @Shared(.voiceAIConsent(.openAI)) var consent
    @Shared(.serverVoiceSupportByServer) var supportByServer: [String: ServerVoiceSupport] = [:]
    @Shared(.voiceTranscripts) var transcripts: [String: VoiceTranscriptRecord] = [:]
    func reset() {
      $consent.withLock { $0 = false }
      $supportByServer.withLock { $0 = [:] }
      $transcripts.withLock { $0 = [:] }
    }
    reset()
    defer { reset() }
    let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "opencode", password: "secret", name: "My Mac")
    let session = OpenCodeSession(id: "ses_voice", title: "Voice", projectID: "proj_1", directory: "/tmp/app", updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
    let configs = LockIsolated<[RealtimeSessionConfig]>([])
    let stream = AsyncThrowingStream.makeStream(of: VoiceCallEvent.self)
    let store = TestStore(initialState: VoiceFeature.State(server: server, session: session)) {
      VoiceFeature()
    } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 1_000)
      $0.serverVoice.checkSupport = { _ in .supported }
      $0.voiceWork.recentMessages = { _, _, _ in [] }
      $0.voiceCall.start = { key, config in
        #expect(key.isEmpty)
        configs.withValue { $0.append(config) }
        stream.continuation.yield(.connected)
        return stream.stream
      }
      $0.voiceCall.setAtEar = { _ in }
      $0.voiceCall.end = { stream.continuation.finish() }
    }
    store.exhaustivity = .off
    await store.send(.start) { $0.pendingAIConsent = .openAI }
    #expect(configs.value.isEmpty)
    await store.send(.aiConsentAnswered(true)) { $0.pendingAIConsent = nil }
    await store.receive(\.start)
    await store.receive(\.callEvent) { $0.phase = .live }
    #expect(consent)
    #expect(configs.value.map(\.serverVoice) == [server])
    stream.continuation.finish()
    await store.receive(\.delegate.ended)
  }

  /// Agreed to OpenAI, but the computer turns out to hold only Google's key:
  /// nothing is heard by Google before the sheet asked for Google.
  @Test func aCallThatMovesToGoogleAsksForGoogle() async {
    @Shared(.voiceAIConsent(.openAI)) var openAI
    @Shared(.voiceAIConsent(.geminiLive)) var google
    @Shared(.serverVoiceSupportByServer) var supportByServer: [String: ServerVoiceSupport] = [:]
    @Shared(.voiceModelsByServer) var models: [String: ServerVoiceModelsAnswer] = [:]
    @Shared(.voiceTranscripts) var transcripts: [String: VoiceTranscriptRecord] = [:]
    func reset() {
      $openAI.withLock { $0 = false }
      $google.withLock { $0 = false }
      $supportByServer.withLock { $0 = [:] }
      $models.withLock { $0 = [:] }
      $transcripts.withLock { $0 = [:] }
    }
    reset()
    defer { reset() }
    $openAI.withLock { $0 = true }
    let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "opencode", password: "secret", name: "My Mac")
    let session = OpenCodeSession(id: "ses_voice", title: "Voice", projectID: "proj_1", directory: "/tmp/app", updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
    let started = LockIsolated(0)
    let store = TestStore(initialState: VoiceFeature.State(server: server, session: session)) {
      VoiceFeature()
    } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 1_000)
      $0.serverVoice.checkSupport = { _ in .supported }
      $0.serverVoice.models = { _ in
        [
          ServerVoiceModel(model: "gpt-live-1", provider: "openai", available: false),
          ServerVoiceModel(model: "gemini-3.8-live", provider: "google", available: true),
        ]
      }
      $0.voiceWork.recentMessages = { _, _, _ in [] }
      $0.voiceCall.start = { _, _ in
        started.withValue { $0 += 1 }
        return .finished()
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.start)
    await store.receive(\.aiConsentNeeded) { $0.pendingAIConsent = .geminiLive }
    #expect(started.value == 0)
    #expect(!google)

    await store.send(.aiConsentAnswered(true)) { $0.pendingAIConsent = nil }
    await store.receive(\.callEnded)
    #expect(google)
    #expect(started.value == 1)
    #expect(store.state.activeRoute == .server(.geminiLive))
  }

  @Test func aTestFlightInstallsServersCarryOver() {
    let testFlight = KeychainStorage.inMemory(), appStore = KeychainStorage.inMemory()
    testFlight.set(Data("servers".utf8), for: "saved-servers")
    testFlight.set(Data("callbacks".utf8), for: "session-notification-callbacks")
    testFlight.set(Data("key".utf8), for: "openai-api-key")
    appStore.adopt(KeychainStorage.carriedFromTestFlight, from: testFlight)
    #expect(appStore.data(for: "saved-servers") == Data("servers".utf8))
    #expect(appStore.data(for: "session-notification-callbacks") == Data("callbacks".utf8))
    #expect(appStore.data(for: "saved-server") == nil)
    // Phone keys stay behind: a key is added here by the person, never carried over.
    #expect(appStore.data(for: "openai-api-key") == nil)

    // A server paired in the App Store build is never replaced by the older one.
    appStore.set(Data("paired here".utf8), for: "saved-servers")
    appStore.adopt(KeychainStorage.carriedFromTestFlight, from: testFlight)
    #expect(appStore.data(for: "saved-servers") == Data("paired here".utf8))
    #expect(testFlight.data(for: "saved-servers") == Data("servers".utf8))
  }

  @Test func notNowEndsTheCallWithoutConsent() async {
    let server = OpenCodeServer(url: "http://127.0.0.1:4096", username: "opencode", password: "secret", name: "My Mac")
    let session = OpenCodeSession(id: "ses_voice", title: "Voice", projectID: "proj_1", directory: "/tmp/app", updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
    var state = VoiceFeature.State(server: server, session: session)
    state.pendingAIConsent = .openAI
    let played = LockIsolated<[Haptic]>([])
    let store = TestStore(initialState: state) {
      VoiceFeature()
    } withDependencies: {
      $0.haptics.play = { haptic in played.withValue { $0.append(haptic) } }
    }
    await store.send(.aiConsentAnswered(false)) { $0.pendingAIConsent = nil }
    await store.receive(\.delegate.ended)
    #expect(played.value == [.cancel])
    #expect(!VoiceAIConsent.isGiven(.openAI))
  }
}
#endif
