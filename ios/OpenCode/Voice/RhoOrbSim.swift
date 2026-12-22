import Foundation
import simd

/// The seven call moments the Rho orb shows. `RhoOrbConfig.rhoPhase` maps the
/// call onto them; the sim turns them into one frame of `RhoOrbUniforms`.
nonisolated enum RhoOrbPhase: Equatable, Sendable, CaseIterable {
  case sleeping, connecting, listening, speaking, bothSpeaking, thinking, confirming
}

/// Thinking's accent, picked from the tool the agent is running: reading and
/// searching sweep a band, shells and edits scatter sparks, the rest reason
/// (a slow breath).
nonisolated enum RhoOrbToolAccent: Equatable, Sendable {
  case reasoning, scan, spark

  private static let scanWords: Set<String> = [
    "read", "reading", "grep", "glob", "search", "searching", "websearch", "web_search", "webfetch",
    "fetch", "look", "find", "list", "scan", "inspect", "check", "browse", "snapshot",
  ]
  private static let sparkWords: Set<String> = [
    "bash", "shell", "edit", "editing", "write", "writing", "run", "running", "apply", "patch",
    "execute", "click", "type", "press", "scroll", "drag", "computer", "update",
  ]

  /// The first keyword token in the tool name wins.
  static func classify(_ tool: String?) -> Self {
    guard let raw = tool?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return .reasoning }
    for token in raw.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }) {
      let word = token.lowercased()
      if scanWords.contains(word) { return .scan }
      if sparkWords.contains(word) { return .spark }
    }
    return .reasoning
  }
}

/// One voice's loudness follower: a fast rise, a slow settle, and a short
/// history the waveform ring draws (newest first).
nonisolated struct RhoVoiceTrace {
  static let count = 64
  private(set) var level: Float = 0
  private var smoothed: Float = 0
  private var steps: [Float]

  init() {
    steps = [Float](repeating: 0, count: Self.count)
  }

  mutating func step(_ input: Float, _ dt: Float) {
    let tau: Float = input > smoothed ? 0.05 : 0.30
    smoothed += (input - smoothed) * (1 - exp(-dt / max(tau, 1e-3)))
    level = smoothed
    steps.removeLast()
    steps.insert(level, at: 0)
  }

  /// Reduce Motion: the level still reads, nothing chases it.
  mutating func setStill(_ input: Float) {
    smoothed = input
    level = input
    steps.removeLast()
    steps.insert(level, at: 0)
  }

  /// The trace `i` frames back.
  func newest(_ i: Int) -> Float { steps[min(max(i, 0), Self.count - 1)] }

  /// The loudest recent step, for the ring's reach.
  var amplitude: Float { steps.prefix(24).max() ?? 0 }
}

/// Shared orb constants: the shadow and rim bleed past the disc, which the
/// placement and the shader agree on.
nonisolated enum RhoOrb {
  static let bleed: Float = 12
}

@inline(__always) nonisolated func rhoClamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
  min(max(v, lo), hi)
}

@inline(__always) nonisolated func rhoSmoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
  let t = rhoClamp((x - a) / (b - a), 0, 1)
  return t * t * (3 - 2 * t)
}

/// The Rho orb's state machine: a plain object the renderer steps at display
/// rate (`AnimationTimeScale` seconds). Nothing here touches the store.
///
/// The look is OpenRho's own: a glass sphere on the midnight ground, a
/// waveform ring both voices draw (agent the top arc, you the bottom), and a
/// signal layer for the phase — a winding arc while connecting, a sweep,
/// scan band or sparks while thinking, a slow pulse while a request waits,
/// dim and still when the call ends.
nonisolated struct RhoOrbSim {
  private(set) var phase = RhoOrbPhase.sleeping
  private(set) var reduceMotion = false
  private var initialized = false
  private var time: Double = 0
  private var phaseElapsed: Float = 0

  /// One weight per phase, easing toward the current one.
  private var weights: [RhoOrbPhase: Float] = Dictionary(uniqueKeysWithValues: RhoOrbPhase.allCases.map { ($0, 0) })

  private(set) var userTrace = RhoVoiceTrace()
  private(set) var agentTrace = RhoVoiceTrace()
  private var userGlow: Float = 0
  private var agentGlow: Float = 0
  private var mutedFollow: Float = 0
  private var muted = false

  private var thinkAngle: Float = 0
  private var connectAngle: Float = 0
  private var confirmClock: Float = 0
  private var breathClock: Float = 0
  private var toolAccent: RhoOrbToolAccent = .reasoning
  private var toolPulse: Float = 0

  /// The body tint, easing between phases (top, bottom).
  private var tintTop = RhoOrbSim.palette(.sleeping).top
  private var tintBottom = RhoOrbSim.palette(.sleeping).bottom

  /// A running tool picks Thinking's accent; a new one flashes the ring.
  mutating func setTool(_ tool: String?) {
    let next = RhoOrbToolAccent.classify(tool)
    if next != toolAccent, tool != nil { toolPulse = 1 }
    toolAccent = next
  }

  mutating func setMuted(_ muted: Bool) { self.muted = muted }

  // MARK: Step

  mutating func step(_ dtSecs: Float, user: Float, agent: Float, phase next: RhoOrbPhase, reduceMotion rm: Bool, tuning: RhoOrbTuning) {
    let dt = dtSecs.isFinite ? rhoClamp(dtSecs, 0, 0.25) : 0
    let (u, a) = (Self.clean(user), Self.clean(agent))
    if !initialized {
      phase = next
      for p in RhoOrbPhase.allCases { weights[p] = p == next ? 1 : 0 }
      let palette = Self.palette(next)
      (tintTop, tintBottom) = (palette.top, palette.bottom)
      mutedFollow = muted ? 1 : 0
      initialized = true
    } else if next != phase {
      phase = next
      phaseElapsed = 0
    }

    reduceMotion = rm
    let follow = rm ? 1 : (1 - exp(-dt / 0.18))
    for p in RhoOrbPhase.allCases {
      weights[p] = (weights[p] ?? 0) + ((p == phase ? 1 : 0) - (weights[p] ?? 0)) * follow
    }
    mutedFollow += ((muted ? 1 : 0) - mutedFollow) * (rm ? 1 : (1 - exp(-dt / 0.12)))

    let palette = Self.palette(phase)
    let tintFollow = rm ? 1 : (1 - exp(-dt / 0.30))
    tintTop += (palette.top - tintTop) * tintFollow
    tintBottom += (palette.bottom - tintBottom) * tintFollow

    // The voices read in every mode; only motion holds still.
    if rm {
      userTrace.setStill(u * Self.inputGain(for: phase))
      agentTrace.setStill(a * Self.inputGain(for: phase))
    } else {
      userTrace.step(u * Self.inputGain(for: phase), dt)
      agentTrace.step(a * Self.inputGain(for: phase), dt)
    }
    let glowFollow = rm ? 1 : (1 - exp(-dt / 0.16))
    userGlow += (rhoSmoothstep(0.02, 0.3, userTrace.level) - userGlow) * glowFollow
    agentGlow += (rhoSmoothstep(0.02, 0.3, agentTrace.level) - agentGlow) * glowFollow

    if !rm {
      time += Double(dt)
      phaseElapsed += dt
      let thinking = weights[.thinking] ?? 0
      thinkAngle += dt * 1.9 * (0.25 + 0.75 * thinking)
      let winding = weights[.connecting] ?? 0
      connectAngle += dt * 3.1 * (0.3 + 0.7 * winding)
      confirmClock += dt
      breathClock += dt * (2 * .pi / 5.2)
      toolPulse = max(0, toolPulse - dt / 0.7)
    }
  }

  private static func clean(_ v: Float) -> Float { v.isFinite ? rhoClamp(v, 0, 1) : 0 }

  /// How loud a voice reads in this phase: sleep and connecting hush both.
  private static func inputGain(for phase: RhoOrbPhase) -> Float {
    switch phase {
    case .sleeping: 0
    case .connecting: 0.25
    case .listening, .thinking, .confirming, .speaking, .bothSpeaking: 1
    }
  }

  // MARK: Palette

  /// The midnight family, per phase: the sphere's top and bottom tint.
  static func palette(_ phase: RhoOrbPhase) -> (top: SIMD3<Float>, bottom: SIMD3<Float>) {
    switch phase {
    case .sleeping: (SIMD3(0.075, 0.09, 0.16), SIMD3(0.035, 0.045, 0.09))
    case .connecting: (SIMD3(0.16, 0.15, 0.34), SIMD3(0.07, 0.08, 0.18))
    case .listening: (SIMD3(0.145, 0.155, 0.30), SIMD3(0.063, 0.098, 0.18))
    case .speaking: (SIMD3(0.24, 0.19, 0.46), SIMD3(0.08, 0.09, 0.22))
    case .bothSpeaking: (SIMD3(0.21, 0.21, 0.44), SIMD3(0.09, 0.11, 0.23))
    case .thinking: (SIMD3(0.13, 0.24, 0.36), SIMD3(0.06, 0.11, 0.21))
    case .confirming: (SIMD3(0.19, 0.16, 0.38), SIMD3(0.07, 0.09, 0.19))
    }
  }

  /// The agent's arc is the house violet; yours is ice.
  static let agentColor = SIMD3<Float>(0.725, 0.678, 1.0)   // --rb-accent night #b9adff
  static let userColor = SIMD3<Float>(0.90, 0.92, 0.97)

  // MARK: Frame

  func frame(_ tuning: RhoOrbTuning, view: RhoOrbPlacement) -> RhoOrbUniforms {
    let w = { p in rhoClamp(self.weights[p] ?? 0, 0, 1) }
    let speaking = w(.speaking) + w(.bothSpeaking)
    let awake = 1 - w(.sleeping)

    // The disc breathes slowly while the call is open, and swells with voice.
    let breath = reduceMotion ? 0 : 0.5 + 0.5 * sin(breathClock)
    let voiceReach = 0.5 * (userTrace.amplitude + agentTrace.amplitude) * tuning.response
    let radiusScale = tuning.restScale
      + (1 - tuning.restScale) * awake
      + 0.02 * breath * awake
      + 0.05 * min(voiceReach, 1)
    let radius = max(tuning.diameter * 0.5 * min(radiusScale, 1.12), 4)

    var u = RhoOrbUniforms()
    let ptPerPx = 1 / view.pixelsPerPoint
    u.view = SIMD4(view.center.x, view.center.y, view.pixelsPerPoint, max(0.78 * ptPerPx, 1e-4))
    u.body = SIMD4(radius, breath, 1 - 0.45 * w(.sleeping), reduceMotion ? 1 : 0)
    u.clock = SIMD4(Float(time.truncatingRemainder(dividingBy: 3600)), thinkAngle, connectAngle, confirmClock)
    u.levels = SIMD4(userTrace.level, agentTrace.level, userGlow, agentGlow)
    u.weightsA = SIMD4(w(.sleeping), w(.connecting), w(.thinking), w(.confirming))
    u.weightsB = SIMD4(w(.listening), speaking, mutedFollow, Float(Self.accentIndex(toolAccent)))
    u.tintTop = SIMD4(tintTop, toolPulse)
    u.tintBottom = SIMD4(tintBottom, 0)
    u.agentColor = SIMD4(Self.agentColor, 0)
    u.userColor = SIMD4(Self.userColor, 0)
    u.ring = SIMD4(0.86, 0.16 * tuning.waveform * tuning.response, max(tuning.ringWidth, 1), Float(RhoVoiceTrace.count))
    u.glow = SIMD4(
      tuning.glow * (0.25 + 0.75 * min(voiceReach + 0.4 * awake, 1)) * (1 - 0.85 * mutedFollow),
      radius * 1.9, 3.2 * min(radiusScale, 1.12), 0
    )
    return u
  }

  private static func accentIndex(_ accent: RhoOrbToolAccent) -> Int {
    switch accent {
    case .reasoning: 0
    case .scan: 1
    case .spark: 2
    }
  }
}

/// Where the orb sits in the drawable: its centre in pixels and how many
/// pixels one point spans.
nonisolated struct RhoOrbPlacement: Equatable {
  var center: SIMD2<Float>
  var pixelsPerPoint: Float
}

/// One frame for `RhoOrb.metal` (same layout, every field a `float4`).
nonisolated struct RhoOrbUniforms {
  /// Centre (px), pixels per point, anti-alias width (px).
  var view = SIMD4<Float>.zero
  /// Radius (pt), breath, dim, Reduce Motion.
  var body = SIMD4<Float>.zero
  /// Time, thinking sweep, connecting arc, confirm clock.
  var clock = SIMD4<Float>.zero
  /// User and agent level, then their glows.
  var levels = SIMD4<Float>.zero
  /// Sleep, connecting, thinking, confirming.
  var weightsA = SIMD4<Float>.zero
  /// Listening, speaking, muted, tool accent (0 reason, 1 scan, 2 spark).
  var weightsB = SIMD4<Float>.zero
  /// Body tint top, the tool pulse; body tint bottom.
  var tintTop = SIMD4<Float>.zero
  var tintBottom = SIMD4<Float>.zero
  /// The two voices' arc colours.
  var agentColor = SIMD4<Float>.zero
  var userColor = SIMD4<Float>.zero
  /// Ring radius as a share of the disc, wave reach (pt), ring width (pt), bin count.
  var ring = SIMD4<Float>.zero
  /// Glow strength, glow reach (pt), shadow drop (pt), unused.
  var glow = SIMD4<Float>.zero
  /// The glass a grown orb feathers into (px: min x, y, max x, y).
  var clipRect = SIMD4<Float>.zero
  /// Its corner and feather (px; corner -1 for none), and the bottom the
  /// ring fades out above, over how many pixels.
  var clipShape = SIMD4<Float>(-1, 0, 1e9, 1)
}
