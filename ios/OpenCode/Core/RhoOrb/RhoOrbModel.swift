// The recipe of the small orb: state and time in, circles and lines out. The same sums as orb-scene.js, held to the same
// numbers by golden.txt: change orb-scene.js first, then this file and RhoOrbModel.kt.
import Foundation

public nonisolated enum RhoOrbState: String, CaseIterable, Sendable {
  case thinking, tool, searching, writing, waiting, done, failed
  case listening, speaking, interrupted, muted

  public var word: String {
    switch self {
    case .thinking: "Thinking"
    case .tool: "Using a tool"
    case .searching: "Searching"
    case .writing: "Writing"
    case .waiting: "Waiting for you"
    case .done: "Done"
    case .failed: "That did not work"
    case .listening: "Listening"
    case .speaking: "Speaking"
    case .interrupted: "Interrupted"
    case .muted: "Muted"
    }
  }

  /// Seconds until nothing moves any more; nil keeps moving.
  var lasts: Double? {
    switch self {
    case .done: 1
    case .failed: 1.3
    case .interrupted: 0.8
    case .muted: 0.7
    default: nil
    }
  }

  var move: RhoOrbMove {
    switch self {
    case .thinking: RhoOrbMove(fps: 15, turn: 0.16, speed: 0.22, orbit: 1)
    case .tool: RhoOrbMove(fps: 17, turn: 0.16, speed: 0.8, orbit: 0.93)
    case .searching: RhoOrbMove(fps: 17, orbit: 1, scan: 1)
    case .writing: RhoOrbMove(fps: 15, turn: 0.05, speed: 0.1, orbit: 0.84, breath: 1)
    case .waiting: RhoOrbMove(fps: 12, orbit: 0.93, ink: 0.75)
    case .done: RhoOrbMove(fps: 24, speed: 1.4, orbit: 1)
    case .failed: RhoOrbMove(fps: 24, orbit: 1, ink: 0.5)
    case .listening: RhoOrbMove(fps: 20, speed: 0.06, orbit: 1, wave: -1)
    case .speaking: RhoOrbMove(fps: 20, speed: 0.16, orbit: 0.88, wave: 1)
    case .interrupted: RhoOrbMove(fps: 24, orbit: 0.76, ink: 0.8)
    case .muted: RhoOrbMove(fps: 20, orbit: 0.76, ink: 0.5)
    }
  }
}

nonisolated struct RhoOrbMove {
  var fps: Double
  var turn = 0.0, speed = 0.0, orbit = 1.0, breath = 0.0, scan = 0.0, ink = 1.0, wave = 0.0
}

nonisolated enum RhoOrbTone: String { case ink, ball, cut }

nonisolated enum RhoOrbMark {
  case dot(x: Double, y: Double, radius: Double, tone: RhoOrbTone, alpha: Double)
  /// Whole pixels, not points.
  case pixel(x: Double, y: Double, side: Double, alpha: Double)
  case line(points: [(x: Double, y: Double)], width: Double, tone: RhoOrbTone, alpha: Double)
}

nonisolated struct RhoOrbModel {
  private(set) var asked: RhoOrbState
  private(set) var tools: Int
  private(set) var isMuted: Bool
  private(set) var state: RhoOrbState
  var level: Double?
  private var now: RhoOrbMove
  private var time = 0.0, since = 0.0, turned = 0.0, round = 0.6, lit = 0.0, rippled = 0.0, loud = 0.5, slash = 0.0, pushed = 0.0
  private var still = false

  init(state: RhoOrbState = .thinking, tools: Int = 0, isMuted: Bool = false, level: Double? = nil) {
    asked = state
    self.tools = tools
    self.isMuted = isMuted
    self.level = level
    self.state = Self.pick(state, isMuted)
    now = self.state.move
    lit = tools > 0 ? 1 : 0
    loud = level ?? 0.5
    slash = isStruck ? 1 : 0
  }

  /// Muted while it listens is a state of its own; muted while the agent speaks or thinks is that movement, struck through.
  private static func pick(_ state: RhoOrbState, _ muted: Bool) -> RhoOrbState { muted && state == .listening ? .muted : state }
  private var isStruck: Bool { isMuted || state == .muted }
  /// Nothing moves any more: the clock can stop.
  var isFinished: Bool { state.lasts.map { since > $0 } ?? false }

  mutating func set(state: RhoOrbState, tools: Int, isMuted: Bool) {
    if tools != self.tools { lit = 1 }
    asked = state
    self.tools = tools
    self.isMuted = isMuted
    let was = self.state
    self.state = Self.pick(state, isMuted)
    if self.state != was { since = 0 }
  }

  /// A finger touched it: the balls run faster for a moment.
  mutating func poke() { pushed = 1 }

  mutating func step(_ passed: Double) {
    let to = state.move, near = 1 - exp(-passed * 7)
    still = false
    time += passed
    since += passed
    lit = max(0, lit - passed * 1.6)
    for key in [\RhoOrbMove.turn, \.speed, \.orbit, \.breath, \.scan, \.ink, \.wave] { now[keyPath: key] += (to[keyPath: key] - now[keyPath: key]) * near }
    turned += now.turn * passed
    pushed *= exp(-passed * 1.4)
    round += (now.speed + pushed * 0.9) * passed
    if to.speed == 0 { round += ((round - 0.02).rounded(.up) - round) * near * 0.6 }  // where the balls come to rest
    rippled += now.wave * passed * 1.1
    loud += (min(1, max(0, level ?? 0.5)) - loud) * (1 - exp(-passed * 14))
    slash += ((isStruck ? 1 : 0) - slash) * (1 - exp(-passed * 12))
  }

  /// To its last picture at once: a slow phone may not have drawn all of the movement in time.
  mutating func settle() {
    guard state.lasts != nil else { return }
    while !isFinished { step(0.1) }
  }

  /// Reduce Motion: the picture that says this state while nothing moves.
  mutating func rest() {
    now = state.move
    round = 0
    still = true
    loud = 0.5
    slash = isStruck ? 1 : 0
  }

  private static let dots: [(upTo: Double, across: Int, balls: Int)] = [(22, 0, 2), (48, 0, 3), (64, 13, 3), (110, 17, 3), (160, 23, 3), (.infinity, 31, 3)]
  private static let circle = Double.pi * 2, tilt = -0.38
  private static func ease(_ x: Double) -> Double {
    let t = min(1, max(0, x))
    return t * t * (3 - 2 * t)
  }

  private struct Ball { var i: Int, front: Bool, x: Double, y: Double, depth: Double }

  /// What to draw at size `s`, in points from the top left. `sharp` = pixels to a point.
  /// `lift` = how much a finger or a wave swells the dots at a place, in points from the middle (0 = not at all).
  func scene(_ s: Double, sharp: Double, lift: ((Double, Double) -> Double)? = nil) -> [RhoOrbMark] {
    var out: [RhoOrbMark] = []
    let circle = Self.circle, side = (s * sharp).rounded()
    // A screen under 2 pixels to a point has its own drawing: dots on whole pixels, larger balls.
    let plain = sharp < 2, grid = side <= 26 ? 3.0 : side <= 40 ? 4.0 : 5.0
    let row = Self.dots.first { s <= $0.upTo }!, count = plain ? (side < 30 ? 2 : 3) : row.balls
    // Beside a line of words there is room for few dots, so there they are small and many, and light and shadow are laid
    // on thicker than on the big orb: that is what makes a ball of it and not a patch.
    let small = !plain && row.across == 0, big = small ? 0.335 : 0.315
    let lines = plain ? max(4, Int((side * 0.62 / grid).rounded())) : small ? max(7, Int((side * big * 2 / 5).rounded())) : row.across
    let across = Double(lines), middle = s / 2, over = still ? 9 : since
    let ball = plain ? (side * 0.075 + (side < 37 ? 1.15 : 0.8)) / sharp : small ? s * 0.085 : s * 0.062 + 0.45
    let out1 = max(0, now.wave) * (still ? 0 : loud), in1 = max(0, -now.wave) * (still ? 0 : loud)
    let shrinks = state == .interrupted && over < 0.4 ? sin(over / 0.4 * .pi) : 0
    let breath = (still ? 0 : now.breath * sin(time * circle * 0.8)) + 0.8 * out1 - 1.3 * shrinks
    let radius = plain ? across * grid / 2 / sharp : s * big * (1 + 0.13 * breath), pitch = radius * 2 / across
    let falls = state == .done ? Self.ease(over / 0.5) : 0, gone = state == .done ? Self.ease((over - 0.3) / 0.3) : 0
    let orbit = now.orbit + 0.12 * out1, wide = (middle - ball * (small ? 1.1 : 1.35)) * orbit * (1 - falls), deep = s * 0.17 * orbit * (1 - falls)
    func dot(_ x: Double, _ y: Double, _ r: Double, _ tone: RhoOrbTone, _ alpha: Double) {
      if r > 0 { out.append(.dot(x: x, y: y, radius: r, tone: tone, alpha: alpha)) }
    }

    let balls = (0..<count).map { i in
      let angle = round * circle + Double(i) * circle / Double(count), x = cos(angle) * wide, y = sin(angle) * deep
      return Ball(
        i: i, front: sin(angle) >= 0, x: middle + x * cos(Self.tilt) - y * sin(Self.tilt),
        y: middle + x * sin(Self.tilt) + y * cos(Self.tilt), depth: sin(angle)
      )
    }
    let glows = state == .waiting ? 0 : state == .tool && tools > 0 ? tools % count : -1
    let quiet = state == .failed || state == .muted
    func paint(_ b: Ball) {
      if state == .failed && b.i == 0 { return }
      var r = ball * (1 + 0.14 * b.depth) * (1 - gone) * (1 - 0.5 * now.scan) * (1 + 0.3 * in1)
      if b.i == glows {
        let beat = state == .waiting ? (still ? 1 : 0.5 - 0.5 * cos(time * circle * 0.3)) : max(0.35, lit)
        dot(b.x, b.y, r * (1.2 + 0.75 * beat), .ball, 0.3)
        r *= 1 + 0.22 * beat
      } else if b.front {
        dot(b.x, b.y, r + max(plain ? 1 / sharp : 0.7, s * 0.025), .cut, 1)
      }
      dot(b.x, b.y, r, quiet ? .ink : .ball, quiet ? 0.5 : (b.i == glows || glows < 0 ? 1 : 0.55) * (1 - 0.5 * now.scan))
    }

    balls.filter { !$0.front }.forEach(paint)
    if gone < 1 {
      if state != .waiting && state != .failed { dot(middle, middle, radius * (1 - gone), .cut, 1) }
      var line = still ? 0 : -cos(time * circle * 0.55)
      if plain { line = (((middle + line * radius) * sharp).rounded() / sharp - middle) / radius }
      var shades: [[(Double, Double, Double)]] = [[], [], [], []]
      let waves = abs(now.wave) * (still ? 0.6 : 0.35 + 0.65 * loud)
      let start = ((side - across * grid + 1) / 2).rounded()
      for row in 0..<lines {
        for column in 0..<lines {
          let x = (Double(column) + 0.5) / across * 2 - 1, y = (Double(row) + 0.5) / across * 2 - 1, far = x * x + y * y
          if far > (plain ? 1.1 : 1.02) { continue }
          let deepness = max(0, 1 - far).squareRoot(), sun = max(0, -0.5 * x - 0.6 * y + 0.62 * deepness)
          let around = atan2(x, deepness + 0.15), band = 0.5 + 0.5 * cos(around * 2 - turned * circle)
          let real = RhoOrbSmall.light(time, (x + 1) / 2, (y + 1) / 2)
          var size = 0.25 + 0.13 * sun + 0.13 * band
          size += 0.2 * real
          if small {
            size = 0.14 + 0.31 * pow(min(1, sun), 0.8)
            size += (0.1 * band + 0.14 * real) * (0.3 + sun)
          }
          if now.scan > 0.01 { size = size * (1 - 0.35 * now.scan) + 0.3 * now.scan * max(0, 1 - abs(y - line) * 2.6) }
          if waves > 0.01 {
            let crest = 0.5 + 0.5 * cos(circle * (far.squareRoot() * 1.15 - rippled))
            size = size * (1 - 0.45 * waves) + 0.34 * waves * crest
          }
          if let lift { size = max(0.08, size + 0.3 * lift(x * radius, y * radius)) }
          if plain {
            let alpha = min(1, (size * 1.8 + 0.12) * (1 + 0.35 * breath)) * now.ink * (1 - gone)
            out.append(.pixel(x: start + Double(column) * grid, y: start + Double(row) * grid, side: grid - 1, alpha: alpha))
          } else {
            shades[min(3, Int(sun * 4))].append((middle + x * radius, middle + y * radius, min(0.5, size) * pitch * (1 - gone)))
          }
        }
      }
      for (i, dots) in shades.enumerated() {
        for d in dots { dot(d.0, d.1, d.2, .ink, now.ink * (small ? 0.45 + 0.55 * Double(i) / 3 : 0.72 + 0.28 * Double(i) / 3)) }
      }
      if now.scan > 0.01 {
        let reach = radius * 1.28, y = middle + line * radius
        let width = plain ? max(2, (side * 0.05).rounded()) / sharp : max(1.2, s * 0.05)
        out.append(.line(points: [(middle - reach, y), (middle + reach, y)], width: width, tone: .ball, alpha: now.scan))
      }
    }
    balls.filter(\.front).forEach(paint)

    if state == .failed {  // one ball falls, bounces once and stays down
      let from = balls[0], floor = s - ball * 1.2 - 0.3, drop = min(1, over / 0.42)
      let up = over > 0.42 && over < 0.82 ? sin((over - 0.42) / 0.4 * .pi) * s * 0.13 : 0
      dot(from.x, from.y + (floor - from.y) * drop * drop - up, ball * 1.15, .ball, 1)
    }
    if state == .done && over > 0.55 {
      let a = (x: middle - 0.24 * s, y: middle + 0.02 * s), b = (x: middle - 0.07 * s, y: middle + 0.19 * s)
      let c = (x: middle + 0.27 * s, y: middle - 0.19 * s), way = Self.ease((over - 0.55) / 0.22) * 1.55
      let one = min(1, way / 0.55), two = max(0, way - 0.55)
      var points = [a, (x: a.x + (b.x - a.x) * one, y: a.y + (b.y - a.y) * one)]
      if two > 0 { points.append((x: b.x + (c.x - b.x) * two, y: b.y + (c.y - b.y) * two)) }
      out.append(.line(points: points, width: max(1.8, s * 0.095), tone: .ball, alpha: 1))
    }
    if slash > 0.02 {  // the microphone is off
      let from = middle - 0.33 * s, to = middle + (-0.33 + 0.66 * slash) * s
      let width = max(plain ? 2 / sharp : 1.5, min(s * 0.06, 2 + s * 0.025))
      out.append(.line(points: [(from, from), (to, to)], width: width * 2.4, tone: .cut, alpha: 1))
      out.append(.line(points: [(from, from), (to, to)], width: width, tone: .ink, alpha: 1))
    }
    return out
  }
}

extension RhoOrbSmall {
  private nonisolated static let lights: [[UInt8]] = frames.map { $0.utf8.map { $0 < 58 ? $0 - 48 : $0 - 87 } }

  /// The real orb's brightness at a place (0 to 1), between two frames.
  nonisolated static func light(_ time: Double, _ x: Double, _ y: Double) -> Double {
    let at = min(side - 1, Int(y * Double(side))) * side + min(side - 1, Int(x * Double(side)))
    let f = time * fps, a = Int(f) % lights.count, part = f - f.rounded(.down)
    return (Double(lights[a][at]) * (1 - part) + Double(lights[(a + 1) % lights.count][at]) * part) / 15
  }
}
