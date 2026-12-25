import CoreGraphics

/// The resting orb's size, under Tuning only (Settings → Diagnostics →
/// Developer Mode → Tuning); `FloatingCall` sizes its window from it.
nonisolated enum RhoOrbTunables {
  static let size = Tunable<CGFloat>("call.rhoOrb.size", "Orb Size", default: 87, in: 44...120, step: 1)

  static func register(in store: TuningStore = .shared) { store.register(size) }
}
