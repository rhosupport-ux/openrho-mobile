import Foundation

/// The house's one "it worked" moment, without its drawing: a circle that forms
/// while something connects, closes when it really did, and gets its check. All
/// times are seconds on one clock the caller reads.
///
/// The circle moves only with real steps (`step`), never by itself towards a
/// made-up percentage; the tap that started it is the first. A failure leaves it
/// open. After a success it stays long enough to be seen, also when connecting
/// took no time at all (`leavesAt`).
nonisolated struct SuccessTimeline: Equatable, Sendable {
  /// How much of the circle and the check is drawn, 0 to 1.
  struct Frame: Equatable {
    var circle: Double
    var check: Double
    var scale: Double
  }

  /// One move of the circle; the last one closes it.
  static let close = 0.25
  /// Where the circle waits for an app nobody is looking at.
  static let held = 0.92
  static let check = 0.24
  static let settle = 0.3
  static let lift = 0.06
  /// How long the finished check stays, and the least the whole moment takes from the tap on.
  static let stay = 1.5
  static let whole = 2.5

  private let startedAt: Double
  private var from = 0.0
  private var to = 0.0
  private var movedAt: Double
  private(set) var succeededAt: Double?
  private(set) var hasFailed = false

  init(startedAt: Double) {
    self.startedAt = startedAt
    movedAt = startedAt
  }

  /// `done` of `total` steps are behind us, the last of which is the success itself.
  mutating func step(_ done: Int, of total: Int, at time: Double) {
    guard succeededAt == nil, !hasFailed, total > 0 else { return }
    let share = Double(min(max(done, 0), total - 1) + 1) / Double(total + 1)
    if share > to { move(to: share, at: time) }
  }

  /// It connected while nobody could see it: the circle stands nearly closed until `succeed`, when the app is back.
  mutating func hold(at time: Double) {
    if succeededAt == nil, !hasFailed, to < Self.held { move(to: Self.held, at: time) }
  }

  mutating func succeed(at time: Double) {
    guard succeededAt == nil, !hasFailed else { return }
    move(to: 1, at: time)
    succeededAt = time
  }

  /// Where the circle is now is where it stops.
  mutating func fail(at time: Double) {
    guard succeededAt == nil, !hasFailed else { return }
    from = circle(at: time)
    to = from
    hasFailed = true
  }

  func frame(at time: Double, reduceMotion: Bool = false) -> Frame {
    if reduceMotion { return Frame(circle: succeededAt == nil ? to : 1, check: succeededAt == nil ? 0 : 1, scale: 1) }
    guard let succeededAt else { return Frame(circle: circle(at: time), check: 0, scale: 1) }
    let drawn = Self.share(time - succeededAt - Self.close, of: Self.check)
    let settled = Self.share(time - succeededAt - Self.close - Self.check, of: Self.settle)
    return Frame(circle: circle(at: time), check: Self.easeOut(drawn), scale: 1 + Self.lift * sin(.pi * settled))
  }

  /// When the circle has closed: the tap on the phone and the confetti belong here.
  var checkedAt: Double? { succeededAt.map { $0 + Self.close } }

  /// When the next screen may come by itself; a tap after the success may bring it sooner.
  var leavesAt: Double? { succeededAt.map { max(startedAt + Self.whole, $0 + Self.close + Self.check + Self.stay) } }

  /// When the drawing comes to rest, so a screen at rest draws no frames.
  var restsAt: Double { succeededAt.map { $0 + Self.close + Self.check + Self.settle } ?? movedAt + Self.close }

  private mutating func move(to share: Double, at time: Double) {
    from = circle(at: time)
    to = share
    movedAt = time
  }

  private func circle(at time: Double) -> Double { from + (to - from) * Self.easeOut(Self.share(time - movedAt, of: Self.close)) }
  private static func share(_ time: Double, of duration: Double) -> Double { min(max(time / duration, 0), 1) }
  private static func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
}

/// Confetti in the two sizes the house has, each piece a pure function of time.
/// `fall` is for a first: the first provider, the first connector, the phone
/// paired. `burst` comes out of the check for every later one. Only for something
/// that really connected, never for a tap or a switch, and never under Reduce Motion.
nonisolated struct Confetti: Equatable, Sendable {
  /// One piece at one moment: its centre, its turn in degrees, how visible it is.
  struct Place: Equatable {
    var x: Double
    var y: Double
    var turn: Double
    var opacity: Double
  }

  struct Piece: Equatable, Sendable {
    fileprivate enum Path: Equatable { case fall(x: Double, drift: Double, enters: Double), burst(angle: Double, reach: Double) }
    let color: Int
    fileprivate let turn: Double
    fileprivate let path: Path

    /// Nil while it isn't on screen.
    func place(at time: Double, width: Double, height: Double) -> Place? {
      switch path {
      case let .fall(x, drift, enters):
        let t = (time - enters) / Confetti.fallTime + 0.5.squareRoot()
        let fallen = 2 * t * t
        guard time >= enters, fallen <= 2.05 else { return nil }
        return Place(x: (x + drift * fallen / 2) * width, y: (fallen - 1) * height, turn: turn * fallen / 2, opacity: 1)
      case let .burst(angle, reach):
        let t = time / Confetti.burstTime
        guard t >= 0, t < 1 else { return nil }
        let out = reach * (1 - (1 - t) * (1 - t))
        // A little gravity, so it falls rather than floats.
        return Place(
          x: width / 2 + cos(angle) * out * width, y: height / 2 + (sin(angle) * out + 0.12 * t * t) * height,
          turn: turn * t, opacity: min(1, (1 - t) * 2.5)
        )
      }
    }
  }

  let pieces: [Piece]
  let lasts: Double

  private static let fallTime = 1.6
  private static let burstTime = 0.7
  private static let pour = 1.3

  /// Over the whole window, as on our buy pages (rhobear-design `confetti`): from
  /// rest one window's height above the top, so a piece crosses in about 0.47 s;
  /// new ones keep coming, and all are gone about 2 s in.
  static func fall(colors: Int, seed: UInt64, count: Int = 70) -> Self {
    var random = Seeded(state: seed)
    let pieces = (0..<count).map { index in
      Piece(color: index % colors, turn: .random(in: -360...360, using: &random), path: .fall(
        x: .random(in: 0...1, using: &random), drift: .random(in: -0.05...0.05, using: &random),
        enters: 0.23 + .random(in: 0...pour, using: &random)
      ))
    }
    return Self(pieces: pieces, lasts: 0.23 + pour + fallTime * (1.025.squareRoot() - 0.5.squareRoot()))
  }

  /// Out of the middle of a square around the check, slowing and fading.
  static func burst(colors: Int, seed: UInt64, count: Int = 18) -> Self {
    var random = Seeded(state: seed)
    let pieces = (0..<count).map { index in
      Piece(color: index % colors, turn: .random(in: -180...180, using: &random), path: .burst(
        angle: 2 * .pi * (Double(index) + .random(in: 0...0.6, using: &random)) / Double(count),
        reach: .random(in: 0.32...0.5, using: &random)
      ))
    }
    return Self(pieces: pieces, lasts: burstTime)
  }

  /// SplitMix64: the same pieces every time.
  private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var z = state
      z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
      z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
      return z ^ (z >> 31)
    }
  }
}
