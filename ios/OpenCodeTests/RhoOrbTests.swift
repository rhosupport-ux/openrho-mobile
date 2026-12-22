import Foundation
import Metal
import Testing
@testable import OpenCode

/// The call's voice orb, OpenRho's own (`RhoOrbSim`, `RhoOrb.metal`).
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

  @Test func toolNamesPickThinkingsAccent() {
    #expect(RhoOrbToolAccent.classify(nil) == .reasoning)
    #expect(RhoOrbToolAccent.classify("read") == .scan)
    #expect(RhoOrbToolAccent.classify("web_search") == .scan)
    #expect(RhoOrbToolAccent.classify("mystery") == .reasoning)
    #expect(RhoOrbToolAccent.classify("websearch") == .scan)
    #expect(RhoOrbToolAccent.classify("bash") == .spark)
    #expect(RhoOrbToolAccent.classify("task") == .reasoning)
  }

  @Test func tunablesDefaultToTheHouseLook() {
    #expect(RhoOrbTuning.current == RhoOrbTuning())
    #expect(RhoOrbTunables.size.defaultValue == 87)
  }

  /// Every field is a `float4`, in the shader's order.
  @Test func uniformsMatchTheShadersLayout() {
    #expect(MemoryLayout<RhoOrbUniforms>.stride == 14 * 16)
    #expect(MemoryLayout<RhoOrbUniforms>.offset(of: \RhoOrbUniforms.clipRect) == 12 * 16)
    #expect(MemoryLayout<RhoOrbUniforms>.offset(of: \RhoOrbUniforms.glow) == 11 * 16)
  }

  @Test func aVoiceLightsTheRingAndStaysFinite() {
    var sim = RhoOrbSim()
    let tuning = RhoOrbTuning()
    var frame = RhoOrbUniforms()
    for i in 0..<240 {
      let level: Float = 0.4 + 0.3 * sin(Float(i) * 0.2)
      sim.step(1 / 120, user: level, agent: 0, phase: .listening, reduceMotion: false, tuning: tuning)
      frame = sim.frame(tuning, view: RhoOrbPlacement(center: [100, 100], pixelsPerPoint: 3))
    }
    #expect(frame.levels.x > 0.05)
    #expect(sim.userTrace.amplitude > 0.05)
    let all = Mirror(reflecting: frame).children.compactMap { $0.value as? SIMD4<Float> }
    #expect(all.count == 14)
    #expect(all.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite })
  }

  @Test func reduceMotionHoldsStill() {
    var sim = RhoOrbSim()
    let tuning = RhoOrbTuning()
    sim.step(0, user: 0, agent: 0.5, phase: .speaking, reduceMotion: true, tuning: tuning)
    let a = sim.frame(tuning, view: RhoOrbPlacement(center: .zero, pixelsPerPoint: 3))
    sim.step(0.5, user: 0, agent: 0.5, phase: .speaking, reduceMotion: true, tuning: tuning)
    let b = sim.frame(tuning, view: RhoOrbPlacement(center: .zero, pixelsPerPoint: 3))
    #expect(a.body.w == 1)
    #expect(a.clock == b.clock)
  }

  @Test func mutingDimsYourArc() {
    var sim = RhoOrbSim()
    let tuning = RhoOrbTuning()
    sim.setMuted(true)
    sim.step(1 / 60, user: 0.6, agent: 0.4, phase: .bothSpeaking, reduceMotion: false, tuning: tuning)
    let frame = sim.frame(tuning, view: RhoOrbPlacement(center: [100, 100], pixelsPerPoint: 3))
    #expect(frame.weightsB.z > 0.5, "The muted weight is up")
    sim.setMuted(false)
    for _ in 0..<120 { sim.step(1 / 60, user: 0.6, agent: 0.4, phase: .bothSpeaking, reduceMotion: false, tuning: tuning) }
    #expect(sim.frame(tuning, view: RhoOrbPlacement(center: [100, 100], pixelsPerPoint: 3)).weightsB.z < 0.05)
  }
}
