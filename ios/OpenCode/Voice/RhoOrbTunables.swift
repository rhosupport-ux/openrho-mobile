import CoreGraphics
import Foundation

/// The Rho orb's look, under Tuning only (Settings → Diagnostics →
/// Developer Mode → Tuning).
nonisolated enum RhoOrbTunables {
  /// The resting orb's diameter; `FloatingCall` sizes its window from it.
  static let size = Tunable<CGFloat>("call.rhoOrb.size", "Orb Size", default: 87, in: 44...120, step: 1)
  static let diameter = Tunable<Double>("call.rhoOrb.diameter", "Disc Size (pt)", default: 88, in: 60...128, step: 1)
  static let restScale = Tunable<Double>("call.rhoOrb.restScale", "Rest Scale", default: 0.82, in: 0.6...1, step: 0.01)
  static let ringWidth = Tunable<Double>("call.rhoOrb.ringWidth", "Ring Width (pt)", default: 2.6, in: 1...6, step: 0.1)
  static let waveform = Tunable<Double>("call.rhoOrb.waveform", "Waveform Reach", default: 1, in: 0.2...2, step: 0.05)
  static let glow = Tunable<Double>("call.rhoOrb.glow", "Glow", default: 0.5, in: 0...1.2, step: 0.02)
  static let brightness = Tunable<Double>("call.rhoOrb.brightness", "Brightness", default: 1.05, in: 0.4...2, step: 0.05)
  static let response = Tunable<Double>("call.rhoOrb.response", "Voice Response", default: 1.6, in: 0.5...4, step: 0.05)

  static func register(in store: TuningStore = .shared) {
    store.register(size)
    store.register(diameter, restScale, ringWidth, waveform, glow, brightness, response)
  }
}

/// The orb's tuning, read once per frame and clamped to its ranges.
nonisolated struct RhoOrbTuning: Equatable {
  var diameter: Float = 88
  var restScale: Float = 0.82
  var ringWidth: Float = 2.6
  var waveform: Float = 1
  var glow: Float = 0.5
  var brightness: Float = 1.05
  var response: Float = 1.6

  static var current: Self {
    typealias T = RhoOrbTunables
    return Self(
      diameter: Float(T.diameter.value), restScale: Float(T.restScale.value),
      ringWidth: Float(T.ringWidth.value), waveform: Float(T.waveform.value),
      glow: Float(T.glow.value), brightness: Float(T.brightness.value),
      response: Float(T.response.value)
    ).clamped()
  }

  func clamped() -> Self {
    func c(_ v: Float, _ lo: Float, _ hi: Float, _ fallback: Float) -> Float { v.isFinite ? min(max(v, lo), hi) : fallback }
    var t = self
    t.diameter = c(diameter, 32, 220, 88)
    t.restScale = c(restScale, 0.5, 1, 0.82)
    t.ringWidth = c(ringWidth, 0.8, 10, 2.6)
    t.waveform = c(waveform, 0.1, 3, 1)
    t.glow = c(glow, 0, 2, 0.5)
    t.brightness = c(brightness, 0.2, 3, 1.05)
    t.response = c(response, 0.2, 6, 1.6)
    return t
  }
}
