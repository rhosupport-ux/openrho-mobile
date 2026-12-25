import SwiftUI

// Our own orb with a light in it, for the call. The sums are Android's LitOrb.kt's: change both.

/// How the light runs in one moment of a call. Everything glides from one to the next.
nonisolated struct LitOrbMove: Equatable, Sendable {
  /// Turns a second.
  var speed: Double
  var power: Double
  /// How wide each of the three lights is.
  var spread: Double
  /// 1: they run round the edge; 0: they wander through the middle.
  var edge: Double
  /// A line of light going up and down.
  var scan = 0.0
  /// They swell and fade slowly, waiting.
  var beat = 0.0

  static func of(_ work: RhoOrbState) -> Self {
    switch work {
    case .speaking: Self(speed: 0.20, power: 1, spread: 0.80, edge: 0.12)
    case .thinking: Self(speed: 0.50, power: 0.95, spread: 0.46, edge: 0.92)
    case .tool: Self(speed: 0.90, power: 1, spread: 0.36, edge: 0.65)
    case .searching: Self(speed: 0.14, power: 0.55, spread: 0.60, edge: 0.60, scan: 1)
    case .waiting: Self(speed: 0.08, power: 1, spread: 0.95, edge: 0, beat: 1)
    case .interrupted: Self(speed: 0.30, power: 0.75, spread: 0.40, edge: 1)
    default: Self(speed: 0.10, power: 0.86, spread: 0.72, edge: 0.80)
    }
  }

  mutating func near(_ to: Self, _ k: Double) {
    speed += (to.speed - speed) * k
    power += (to.power - power) * k
    spread += (to.spread - spread) * k
    edge += (to.edge - edge) * k
    scan += (to.scan - scan) * k
    beat += (to.beat - beat) * k
  }
}

/// The light in the orb: time, the call's moment and the voice in, a brightness at every place out.
nonisolated struct LitOrbModel: Sendable {
  private struct Light { var x = 0.0, y = 0.0, strength = 0.0 }
  private static let turn = Double.pi * 2
  private static let right = [1, -0.62, 0.41], down = [0.73, 0.90, -0.55], share = [1, 0.82, 0.66]

  private(set) var move: LitOrbMove
  /// 0 the theme's colour, 1 red: the microphone is off.
  private(set) var red: Double
  /// The voice, quick to rise and slow to fall.
  private(set) var loud = 0.0
  private var phase = 0.2, time = 0.0, ripple = 0.0, width = 1.0
  private var lights = [Light](repeating: Light(), count: 3)

  init(work: RhoOrbState, isMuted: Bool) {
    move = .of(work)
    red = isMuted ? 1 : 0
    place()
  }

  mutating func step(_ passed: Double, work: RhoOrbState, isMuted: Bool, level: Double) {
    move.near(.of(work), 1 - exp(-passed * 5))
    red += ((isMuted ? 1 : 0) - red) * (1 - exp(-passed * 9))
    let heard = min(1, max(0, level))
    loud += (heard - loud) * (1 - exp(-passed * (heard > loud ? 18 : 6)))
    time += passed
    phase += move.speed * (1 + 0.9 * loud) * passed
    ripple += (0.9 + 0.8 * loud) * passed
    place()
  }

  /// Animations off: one picture for each moment.
  mutating func rest(work: RhoOrbState, isMuted: Bool) {
    move = .of(work)
    red = isMuted ? 1 : 0
    loud = 0.3
    phase = 0.4
    time = 0.7
    ripple = 0.8
    place()
  }

  private mutating func place() {
    func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * move.edge }
    let push = 0.85 + 0.3 * loud, turned = Self.turn * phase
    for i in lights.indices {
      let round = turned - Double(i) * 0.62
      lights[i].x = mix(0.60 * push * cos(turned * Self.right[i] + Double(i) * 2.1), 0.84 * cos(round))
      lights[i].y = mix(0.56 * push * sin(turned * Self.down[i] + Double(i) * 1.3), 0.84 * sin(round))
      lights[i].strength = min(1, move.power * Self.share[i] * (1 - 0.35 * move.beat * (1 - sin(Self.turn * time * 0.35))))
    }
    width = 0.20 + 0.34 * move.spread * (0.55 + 0.55 * loud) + 0.10 * move.edge * loud
  }

  /// At a place in the orb (its middle is 0, its edge 1), from 0 to 1.
  func brightness(_ x: Double, _ y: Double) -> Double {
    let far = (x * x + y * y).squareRoot(), high = max(0, 1 - far * far).squareRoot(), turned = Self.turn * phase
    let bentX = x + 0.17 * move.spread * sin(3.1 * y + turned * 0.7 + 1)
    let bentY = y + 0.17 * move.spread * cos(2.7 * x - turned * 0.5)
    var dark = 1.0
    for light in lights {
      let dx = bentX - light.x, dy = bentY - light.y
      dark *= 1 - light.strength * exp(-(dx * dx + dy * dy) / (width * width))
    }
    let t = min(1, max(0, (1 - dark - 0.04) / 0.96))
    var lit = 0.90 * t * t * (3 - 2 * t)
    lit *= 1 + 0.28 * loud * move.power * (1 - move.edge) * sin(Self.turn * (far * 1.5 - ripple))
    if move.scan > 0.01 {
      let line = (y + 0.85 * cos(Self.turn * time * 0.55)) / 0.13
      lit += 0.9 * move.scan * exp(-line * line)
    }
    lit *= 0.5 + 0.5 * high  // a ball: less of it shows toward the edge
    let sun: Double = max(0, -0.5 * x - 0.6 * y + 0.62 * high)
    let rim: Double = 0.25 + 0.75 * max(0, -0.6 * x - 0.8 * y)
    lit += 0.07 + 0.10 * sun
    lit += 0.30 * pow(far, 7) * rim
    return min(1, max(0, lit))
  }
}

/// The orb's colours, all made from one: the theme's orb colour, or red.
nonisolated struct LitOrbInk: Sendable {
  struct Tone: Equatable, Sendable {
    var r, g, b: Double
    func mixed(_ to: Tone, _ k: Double) -> Tone { Tone(r: r + (to.r - r) * k, g: g + (to.g - g) * k, b: b + (to.b - b) * k) }
    func color(_ alpha: Double = 1) -> Color { Color(.sRGB, red: r, green: g, blue: b, opacity: alpha) }
    static let black = Tone(r: 0, g: 0, b: 0), white = Tone(r: 1, g: 1, b: 1), red = Tone(r: 0.84, g: 0.20, b: 0.24)

    /// A pale accent (a night theme's) with its colour back in it.
    var deep: Tone {
      let most = max(r, g, b), less = 0.4 * min(r, g, b)
      guard most > less else { return self }
      let back = most / (most - less)
      return Tone(r: (r - less) * back, g: (g - less) * back, b: (b - less) * back)
    }
  }

  let base: Tone

  init(accent: Tone, red: Double) { base = accent.deep.mixed(.red, min(1, max(0, red))) }

  var bodyLit: Color { base.mixed(.black, 0.70).color() }
  var bodyDark: Color { base.mixed(.black, 0.92).color() }
  var rim: Tone { base.mixed(.white, 0.70) }

  /// The dot at a brightness.
  func dot(_ light: Double) -> Color {
    let low = base.mixed(.black, 0.58), high = base.mixed(.white, 0.60), top = base.mixed(.white, 0.96)
    let tone = light < 0.42 ? low.mixed(base, light / 0.42) : light < 0.74 ? base.mixed(high, (light - 0.42) / 0.32) : high.mixed(top, (light - 0.74) / 0.26)
    return tone.color(0.30 + 0.70 * light)
  }
}

/// Our orb in a call: a ball of dots that fills its place, with light running
/// through it. The light follows what the call does and the voice that speaks;
/// muted, all of it is red. The view is `glow` times the orb, for what shines past its edge.
struct LitOrb: View {
  static let glow: CGFloat = 1.16
  private static let shades = 20

  var work: RhoOrbState
  var isMuted: Bool
  var radius: CGFloat
  /// Dots from side to side.
  var across: Int
  var isHidden: Bool
  /// How loud the voice is now, 0 to 1. Asked once per picture, so a call does not redraw the view.
  var level: () -> Double

  @State private var clock = Clock()
  @Environment(\.self) private var environment
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    let accent = ThemePalette.orb.resolve(in: environment).tone
    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || isHidden || scenePhase != .active)) { timeline in
      Canvas { context, size in
        let orb = clock.picture(at: timeline.date.timeIntervalSinceReferenceDate, work: work, isMuted: isMuted, isStill: reduceMotion, level: level)
        draw(orb, ink: LitOrbInk(accent: accent, red: orb.red), middle: CGPoint(x: size.width / 2, y: size.height / 2), in: context)
      }
    }
    .frame(width: radius * 2 * Self.glow, height: radius * 2 * Self.glow)
  }

  private func draw(_ orb: LitOrbModel, ink: LitOrbInk, middle: CGPoint, in context: GraphicsContext) {
    guard radius >= 1 else { return }
    func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGRect { CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2) }
    let strong = 0.10 + 0.25 * orb.loud * orb.move.power
    context.fill(
      Path(ellipseIn: circle(middle.x, middle.y, radius * Self.glow)),
      with: .radialGradient(
        Gradient(colors: [ink.base.color(strong), ink.base.color(strong / 4), ink.base.color(0)]),
        center: middle, startRadius: radius, endRadius: radius * Self.glow
      )
    )
    context.fill(
      Path(ellipseIn: circle(middle.x, middle.y, radius)),
      with: .radialGradient(
        Gradient(colors: [ink.bodyLit, ink.bodyDark]),
        center: CGPoint(x: middle.x - 0.35 * radius, y: middle.y - 0.45 * radius), startRadius: 0, endRadius: radius * 1.5
      )
    )

    let pitch = 2 / Double(across)
    var dots = [Path](repeating: Path(), count: Self.shades)
    for row in 0..<across {
      for column in 0..<across {
        let x = (Double(column) + 0.5) * pitch - 1, y = (Double(row) + 0.5) * pitch - 1
        guard x * x + y * y < 0.955 else { continue }
        let shade = min(Self.shades - 1, Int(orb.brightness(x, y) * Double(Self.shades)))
        let r = (0.20 + 0.27 * Self.light(shade)) * pitch * radius
        dots[shade].addEllipse(in: circle(middle.x + x * radius, middle.y + y * radius, r))
      }
    }
    for (shade, path) in dots.enumerated() where !path.isEmpty {
      context.fill(path, with: .color(ink.dot(Self.light(shade))))
    }

    let line = max(1, radius * 0.02)
    context.stroke(
      Path(ellipseIn: circle(middle.x, middle.y, radius - line / 2)),
      with: .linearGradient(
        Gradient(colors: [ink.rim.color(0.75), ink.rim.color(0.16)]),
        startPoint: CGPoint(x: middle.x - 0.6 * radius, y: middle.y - 0.8 * radius),
        endPoint: CGPoint(x: middle.x + 0.3 * radius, y: middle.y + 0.4 * radius)
      ),
      lineWidth: line
    )
  }

  private static func light(_ shade: Int) -> Double { (Double(shade) + 0.5) / Double(shades) }

  /// Holds the model between pictures. A class, so that a picture never redraws the view.
  private final class Clock {
    nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
    private var model: LitOrbModel?
    private var last: Double?

    func picture(at now: Double, work: RhoOrbState, isMuted: Bool, isStill: Bool, level: () -> Double) -> LitOrbModel {
      var orb = model ?? LitOrbModel(work: work, isMuted: isMuted)
      if isStill {
        orb.rest(work: work, isMuted: isMuted)
      } else {
        orb.step(min(0.1, max(0, now - (last ?? now))), work: work, isMuted: isMuted, level: level())
      }
      last = now
      model = orb
      return orb
    }
  }
}

private extension Color.Resolved {
  nonisolated var tone: LitOrbInk.Tone { LitOrbInk.Tone(r: Double(red), g: Double(green), b: Double(blue)) }
}
