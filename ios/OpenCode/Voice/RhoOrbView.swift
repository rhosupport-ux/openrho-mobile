import MetalKit
import SwiftUI

nonisolated struct RhoOrbConfig: Equatable {
  var mood: FloatingCallMood
  var isMuted: Bool
  var isSpeaking: Bool
  var scene: FloatingCallScene?
  /// Where the disc sits when the view is bigger than it (One Shape's card
  /// and sheet). Nil centres it in the view.
  var bloom: RhoOrbBloom?
  /// The tool the agent is running, which picks Thinking's accent.
  var tool: String?

  /// The orb's phase for this call moment: speech first, then a request,
  /// work, and an open, listening call.
  func rhoPhase(userLevel: Float) -> RhoOrbPhase {
    if let scene {
      switch scene {
      case .idle, .listening: return .listening
      case .agentSpeaking: return .speaking
      case .bothSpeaking: return isMuted ? .speaking : .bothSpeaking
      case .thinking: return .thinking
      case .needsInput: return .confirming
      }
    }
    if mood == .connecting { return .connecting }
    if mood == .ended { return .sleeping }
    let talking = !isMuted && userLevel > 0.06
    if isSpeaking { return talking ? .bothSpeaking : .speaking }
    if mood == .needsInput { return .confirming }
    if mood == .thinking { return .thinking }
    return .listening
  }
}

/// The disc inside a bigger field, in the view's points.
nonisolated struct RhoOrbBloom: Equatable, Sendable {
  var center: CGPoint
  var radius: CGFloat
  /// The ring below this fades out over `fade` points above it.
  var bottom: CGFloat = .greatestFiniteMagnitude
  var fade: CGFloat = 0.5
  /// The glass the disc sits in, which it feathers into (the card or sheet).
  var visible: CGRect?

  /// The glass the placed orb feathers into, in the view's points: what's
  /// visible of the shape, or the disc itself (the orb); its corner; and
  /// how far in they fade, less on a small shape.
  func edge(feather: Double) -> (shape: CGRect, corner: CGFloat, feather: CGFloat) {
    let shape = visible ?? CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    let half = min(shape.width, shape.height) / 2
    let corner = FloatingCallStageTunables.cardRadius.value
    return (shape, visible == nil ? radius : min(corner, half), min(CGFloat(feather), 0.18 * half))
  }
}

/// The call's voice orb: Rho's glass sphere and waveform ring
/// (`RhoOrbSim`, `RhoOrb.metal`).
struct RhoOrbView: View {
  var config: RhoOrbConfig
  var isHidden = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let tuning = RhoOrbTuning.current
    DotScopeMetalView(
      state: config, isStill: reduceMotion, isPaused: isHidden || scenePhase != .active,
      isDark: colorScheme == .dark, makeRenderer: RhoOrbRenderer.make
    ) { renderer in
      let changed = renderer.config != config || renderer.tuning != tuning
      renderer.config = config
      renderer.tuning = tuning
      return changed
    }
    .onAppear { RhoOrbTunables.register() }
    .accessibilityHidden(true)
  }
}

/// Steps `RhoOrbSim` at display rate and hands one uniforms frame plus the
/// newest trace steps to `rhoOrbFragment`, in one command buffer.
final class RhoOrbRenderer: NSObject, MTKViewDelegate, DotScopeMetalRenderer {
  nonisolated private static let pipeline = DotScopeMetalShared.make(fragment: "rhoOrbFragment")
  static func make() -> RhoOrbRenderer? {
    guard let pipeline else { return nil }
    return RhoOrbRenderer(pipeline)
  }

  private let metal: DotScopeMetalShared
  private var sim = RhoOrbSim()
  /// Both voices' newest 64 steps (x user, y agent), written every frame.
  private var traces: MTLBuffer?
  private var tool: String?
  private var last: Double?
  var config = RhoOrbConfig(mood: .live, isMuted: false, isSpeaking: false)
  var tuning = RhoOrbTuning()
  /// The midnight glass looks the same in light and dark.
  var isDark = true
  var isStill = false
  var device: MTLDevice { metal.device }

  private init(_ metal: DotScopeMetalShared) {
    self.metal = metal
    super.init()
  }

  func resetClock() { last = nil }
  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { if isStill { view.setNeedsDisplay() } }

  func draw(in view: MTKView) {
    let size = view.drawableSize, scale = CGFloat(view.contentScaleFactor)
    guard size.width >= 1, size.height >= 1, scale > 0 else { return }
    let tuning = tuning.clamped()
    if traces == nil {
      traces = metal.device.makeBuffer(
        length: RhoVoiceTrace.count * MemoryLayout<SIMD2<Float>>.stride, options: .storageModeShared
      )
    }
    guard let traces else { return }
    let now = CACurrentMediaTime()
    let dt = AnimationTimeScale.shared.scaledDelta(max(0, min(0.05, now - (last ?? now))))
    last = isStill ? nil : now

    let levels = voice(at: now)
    if config.tool != tool {
      tool = config.tool
      sim.setTool(tool)
    }
    sim.setMuted(config.isMuted)
    sim.step(Float(dt), user: levels.x, agent: levels.y, phase: config.rhoPhase(userLevel: levels.x), reduceMotion: isStill, tuning: tuning)
    var uniforms = sim.frame(tuning, view: placement(size: size, scale: scale, tuning: tuning))
    if let bloom = config.bloom {
      if bloom.visible != nil {
        let edge = bloom.edge(feather: 8)
        uniforms.clipRect = SIMD4(
          Float(edge.shape.minX * scale), Float(edge.shape.minY * scale), Float(edge.shape.maxX * scale), Float(edge.shape.maxY * scale)
        )
        uniforms.clipShape.x = Float(edge.corner * scale)
        uniforms.clipShape.y = Float(edge.feather * scale)
      }
      uniforms.clipShape.z = Float(min(bloom.bottom, 1e6) * scale)
      uniforms.clipShape.w = Float(max(0.5, bloom.fade) * scale)
    }
    let traceOut = UnsafeMutableBufferPointer(
      start: traces.contents().bindMemory(to: SIMD2<Float>.self, capacity: RhoVoiceTrace.count),
      count: RhoVoiceTrace.count
    )
    for i in 0..<RhoVoiceTrace.count {
      traceOut[i] = SIMD2(sim.userTrace.newest(i), sim.agentTrace.newest(i))
    }

    guard let commands = metal.queue.makeCommandBuffer() else { return }
    metal.encodeTriangle(in: view, commands: commands, uniforms: uniforms, buffer: traces)
  }

  /// The disc's centre and scale in the drawable. A bloom's circle is the
  /// sphere (the glass around it clips the shadow); otherwise the sphere and
  /// its shadow bleed fill the view.
  private func placement(size: CGSize, scale: CGFloat, tuning: RhoOrbTuning) -> RhoOrbPlacement {
    if let bloom = config.bloom {
      return RhoOrbPlacement(
        center: [Float(bloom.center.x * scale), Float(bloom.center.y * scale)],
        pixelsPerPoint: max(Float(bloom.radius * scale) / (0.5 * tuning.diameter), 0.1)
      )
    }
    let box = tuning.diameter + 2 * RhoOrb.bleed
    return RhoOrbPlacement(
      center: [Float(size.width) / 2, Float(size.height) / 2],
      pixelsPerPoint: max(Float(min(size.width, size.height)) / box, 0.1)
    )
  }

  private func voice(at time: Double) -> SIMD2<Float> {
    var levels: SIMD2<Float>
    if let scene = config.scene {
      let virtualTime = AnimationTimeScale.shared.now(at: time)
      let you = Float(RhoOrbVoiceSignal.sample(at: virtualTime, seed: 0.4).level)
      let agent = Float(RhoOrbVoiceSignal.sample(at: virtualTime, seed: 1.9).level)
      switch scene {
      case .listening: levels = [you, 0]
      case .agentSpeaking: levels = [0, agent]
      case .bothSpeaking: levels = [you, agent]
      case .idle, .thinking, .needsInput: levels = .zero
      }
    } else {
      let live = VoiceAudioLevels.shared.snapshot()
      levels = [live.user, live.assistant]
    }
    if config.isMuted { levels.x = 0 }
    return levels
  }
}

/// A made-up voice for scripted orbs (the previews, the lab): phrases of
/// syllables with pauses between them, stressed syllables that make onsets,
/// and a falling intonation with bright consonants for Voice Tone. Levels
/// only: nothing plays.
nonisolated enum RhoOrbVoiceSignal {
  static func sample(at time: Double, seed: Double) -> (level: Double, tone: Double) {
    let period = 3.6
    let clock = time + seed * 1.7
    let phrase = floor(clock / period)
    let local = clock - phrase * period
    let length = 1.7 + 1.1 * hash(phrase, seed)
    let contour = 0.62 - 0.3 * min(1, local / length) + 0.12 * sin(local * 2.3 + seed)
    guard local < length else { return (0, contour) }
    let edges = smooth(local / 0.12) * smooth((length - local) / 0.25)
    let beat = local * (4.2 + 0.8 * hash(phrase + 9, seed))
    let syllable = floor(beat)
    let within = beat - syllable
    let shape = pow(sin(.pi * within), 1.5)
    let stress = 0.5 + 0.5 * hash(syllable + phrase * 31, seed)
    let hiss = hash(syllable * 7 + phrase, seed + 3) > 0.72 ? 0.35 * (1 - shape) : 0
    let level = edges * (0.15 + 0.75 * shape * stress)
    return (level, min(1, max(0, contour + hiss + 0.15 * (stress - 0.5))))
  }

  private static func hash(_ n: Double, _ seed: Double) -> Double {
    let x = sin(n * 12.9898 + seed * 78.233) * 43758.5453
    return x - floor(x)
  }

  private static func smooth(_ x: Double) -> Double {
    let t = max(0, min(1, x))
    return t * t * (3 - 2 * t)
  }
}
