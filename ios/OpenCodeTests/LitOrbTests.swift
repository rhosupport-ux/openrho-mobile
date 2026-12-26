import Foundation
import Testing
@testable import OpenCode

/// The light in the call's orb: it follows the voice and the moment, and muted is red. The same as Android's LitOrbTests.kt.
struct LitOrbTests {
  private func run(_ orb: inout LitOrbModel, _ seconds: Double, _ work: RhoOrbState, isMuted: Bool = false, level: Double = 0) {
    for _ in 0..<Int(seconds * 30) { orb.step(1 / 30, work: work, isMuted: isMuted, level: level) }
  }

  private func picture(_ orb: LitOrbModel) -> [Double] {
    var lit: [Double] = []
    for row in -9...9 {
      for column in -9...9 {
        let x = Double(column) / 10, y = Double(row) / 10
        if x * x + y * y < 1 { lit.append(orb.brightness(x, y)) }
      }
    }
    return lit
  }

  @Test func theVoiceMakesMoreLight() {
    var quiet = LitOrbModel(work: .speaking, isMuted: false), loud = quiet
    // Over some seconds: one moment alone depends on where the light is.
    var less = 0.0, more = 0.0
    for _ in 0..<60 {
      run(&quiet, 0.1, .speaking)
      run(&loud, 0.1, .speaking, level: 1)
      less += picture(quiet).reduce(0, +)
      more += picture(loud).reduce(0, +)
    }
    #expect(more > less * 1.2)
  }

  @Test func mutedTurnsRedAndBack() {
    var orb = LitOrbModel(work: .listening, isMuted: false)
    #expect(orb.red == 0)
    run(&orb, 1, .listening, isMuted: true)
    #expect(orb.red > 0.99)
    let muted = LitOrbInk(accent: LitOrbInk.Tone(r: 0.66, g: 0.64, b: 1), red: orb.red).base
    #expect(muted.r > 3 * muted.g && muted.r > 3 * muted.b)
    run(&orb, 1, .listening)
    #expect(orb.red < 0.01)
  }

  @Test(arguments: [RhoOrbState.thinking, .tool, .searching, .waiting, .listening, .speaking, .interrupted], [0.0, 1.0])
  func everyMomentIsLitAndMoves(work: RhoOrbState, level: Double) {
    var orb = LitOrbModel(work: work, isMuted: false)
    run(&orb, 1, work, level: level)
    let before = picture(orb)
    #expect(before.allSatisfy { (0...1).contains($0) })
    #expect((before.max() ?? 0) > 0.3)
    run(&orb, 0.5, work, level: level)
    #expect(picture(orb) != before)
  }

  @Test func withoutAnimationsAMomentIsOnePicture() {
    var one = LitOrbModel(work: .thinking, isMuted: false), other = LitOrbModel(work: .speaking, isMuted: true)
    one.rest(work: .thinking, isMuted: false)
    run(&other, 3, .speaking)
    other.rest(work: .thinking, isMuted: false)
    #expect(picture(one) == picture(other))
  }
}
