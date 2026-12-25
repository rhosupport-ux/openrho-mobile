import Testing
@testable import OpenCode

/// The call's orb, our own (`RhoOrbAtWork`).
@Suite struct RhoOrbTests {
  private func config(_ mood: FloatingCallMood, speaking: Bool = false, muted: Bool = false, scene: FloatingCallScene? = nil) -> RhoOrbConfig {
    RhoOrbConfig(mood: mood, isMuted: muted, isSpeaking: speaking, scene: scene)
  }

  @Test func callMomentsMapToOrbPhases() {
    #expect(config(.connecting).rhoPhase(userLevel: 0) == .connecting)
    #expect(config(.live).rhoPhase(userLevel: 0) == .listening)
    #expect(config(.live).rhoPhase(userLevel: 0.5) == .listening)
    #expect(config(.live, speaking: true).rhoPhase(userLevel: 0) == .speaking)
    #expect(config(.thinking, speaking: true).rhoPhase(userLevel: 0.5) == .bothSpeaking)
    #expect(config(.live, speaking: true, muted: true).rhoPhase(userLevel: 0.5) == .speaking)
    #expect(config(.thinking).rhoPhase(userLevel: 0) == .thinking)
    #expect(config(.needsInput).rhoPhase(userLevel: 0) == .confirming)
    #expect(config(.ended).rhoPhase(userLevel: 0) == .sleeping)
    #expect(config(.live, scene: .needsInput).rhoPhase(userLevel: 0) == .confirming)
    #expect(config(.live, muted: true, scene: .bothSpeaking).rhoPhase(userLevel: 0) == .speaking)
  }

  @Test func toolNamesSayWhatTheToolDoes() {
    #expect(RhoOrbToolAccent.classify(nil) == .reasoning)
    #expect(RhoOrbToolAccent.classify("read") == .scan)
    #expect(RhoOrbToolAccent.classify("web_search") == .scan)
    #expect(RhoOrbToolAccent.classify("mystery") == .reasoning)
    #expect(RhoOrbToolAccent.classify("websearch") == .scan)
    #expect(RhoOrbToolAccent.classify("bash") == .spark)
    #expect(RhoOrbToolAccent.classify("task") == .reasoning)
  }

  @Test func ourOrbShowsWhatTheCallDoes() {
    func thinking(_ tool: String?) -> RhoOrbState {
      RhoOrbConfig(mood: .thinking, isMuted: false, isSpeaking: false, tool: tool).work(userLevel: 0)
    }
    #expect(config(.connecting).work(userLevel: 0) == .thinking)
    #expect(config(.live).work(userLevel: 0.5) == .listening)
    #expect(config(.live, speaking: true).work(userLevel: 0) == .speaking)
    #expect(config(.live, speaking: true).work(userLevel: 0.5) == .interrupted)
    #expect(config(.live, speaking: true, muted: true).work(userLevel: 0.5) == .speaking)
    #expect(config(.needsInput).work(userLevel: 0) == .waiting)
    #expect(config(.ended).work(userLevel: 0) == .listening)
    #expect(thinking(nil) == .thinking)
    #expect(thinking("grep") == .searching)
    #expect(thinking("bash") == .tool)
  }

  @Test func theOrbKeepsItsSize() {
    #expect(RhoOrbTunables.size.defaultValue == 87)
  }
}
