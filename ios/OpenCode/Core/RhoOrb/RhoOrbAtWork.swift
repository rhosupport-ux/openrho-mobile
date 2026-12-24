// The Rho orb, small, at work or in a call. The drawing is RhoOrbModel.swift; this file only puts it on an iPhone.
import SwiftUI

public struct RhoOrbAtWork: View {
  private let state: RhoOrbState
  private let size: CGFloat
  private let tools: Int
  private let isMuted: Bool
  private let word: String
  private let showsWord: Bool
  private let ink: Color
  private let ball: Color
  private let good: Color
  private let bad: Color
  private let isHidden: Bool
  private let level: (() -> Double)?

  @State private var clock = Clock()
  @State private var isFinished: Bool
  @State private var hasShown = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.transcriptTimelineGate) private var timelineGate
  @Environment(\.displayScale) private var displayScale

  /// - Parameters:
  ///   - tools: how many tools this turn has used; each new one lights a ball.
  ///   - word: what is read out, and shown beside the orb when `showsWord`. Nil says the state.
  ///   - level: how loud the voice is now, 0 to 1. Asked once per picture, so a call does not redraw the view.
  ///   - isHidden: something covers it: it stops.
  ///   - isSettled: its first state ended long ago: it shows how that ended, not how it got there.
  public init(
    _ state: RhoOrbState, size: CGFloat = 20, tools: Int = 0, isMuted: Bool = false, word: String? = nil, showsWord: Bool = true,
    ink: Color = .primary, ball: Color = .accentColor, good: Color = .green, bad: Color = .red, isHidden: Bool = false, isSettled: Bool = false,
    level: (() -> Double)? = nil
  ) {
    self.state = state
    self.size = size
    self.tools = tools
    self.isMuted = isMuted
    let listens = isMuted && state == .listening
    self.word = (word ?? (listens ? RhoOrbState.muted.word : state.word)) + (isMuted && !listens && state != .muted ? ", muted" : "")
    self.showsWord = showsWord
    self.ink = ink
    self.ball = ball
    self.good = good
    self.bad = bad
    self.isHidden = isHidden
    _isFinished = State(initialValue: isSettled)
    self.level = level
  }

  private struct Moment: Hashable { var state: RhoOrbState, isMuted: Bool }

  /// A transcript row's own scene phase says nothing; its list's gate does.
  private var isOffScreen: Bool { timelineGate?.isPaused ?? (scenePhase != .active) }

  public var body: some View {
    HStack(spacing: 8) {
      TimelineView(.animation(
        minimumInterval: 1 / state.move.fps, paused: reduceMotion || isHidden || isFinished || isOffScreen
      )) { timeline in
        Canvas { context, _ in
          let marks = clock.picture(
            at: timeline.date.timeIntervalSinceReferenceDate, state: state, tools: tools, isMuted: isMuted,
            level: level?(), size: size, sharp: displayScale, isStill: reduceMotion, isFinished: isFinished
          )
          // A layer of its own: what a ball cuts away must not cut the screen behind the orb.
          context.drawLayer { layer in draw(marks, in: &layer) }
        }
      }
      .frame(width: size, height: size)
      if showsWord || reduceMotion { Text(word) }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(word)
    .accessibilityAddTraits(.updatesFrequently)
    .task(id: Moment(state: state, isMuted: isMuted)) {
      let wasSettled = isFinished && !hasShown
      hasShown = true
      if wasSettled { return }
      isFinished = false
      let shown = isMuted && state == .listening ? .muted : state
      guard let lasts = shown.lasts, (try? await Task.sleep(for: .seconds(lasts + 0.2))) != nil else { return }
      isFinished = true
    }
  }

  private func draw(_ marks: [RhoOrbMark], in layer: inout GraphicsContext) {
    let accent = state == .done ? good : state == .failed ? bad : ball
    func start(_ tone: RhoOrbTone, _ alpha: Double) -> GraphicsContext.Shading {
      layer.blendMode = tone == .cut ? .destinationOut : .normal
      layer.opacity = alpha
      return .color(tone == .ball ? accent : tone == .ink ? ink : .black)
    }
    for mark in marks {
      switch mark {
      case let .dot(x, y, radius, tone, alpha):
        let shading = start(tone, alpha)
        layer.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: shading)
      case let .pixel(x, y, side, alpha):
        let shading = start(.ink, alpha), box = CGRect(x: x / displayScale, y: y / displayScale, width: side / displayScale, height: side / displayScale)
        layer.fill(side < 3 ? Path(box) : Path(ellipseIn: box), with: shading)
      case let .line(points, width, tone, alpha):
        let shading = start(tone, alpha)
        var path = Path()
        path.move(to: CGPoint(x: points[0].x, y: points[0].y))
        for p in points.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
        layer.stroke(path, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
      }
    }
  }

  /// Holds the model between pictures. A class, so that a picture never redraws the view.
  private final class Clock {
    nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
    private var model: RhoOrbModel?
    private var last: Double?

    func picture(
      at now: Double, state: RhoOrbState, tools: Int, isMuted: Bool, level: Double?, size: Double, sharp: Double, isStill: Bool, isFinished: Bool
    ) -> [RhoOrbMark] {
      var orb = model ?? RhoOrbModel(state: state, tools: tools, isMuted: isMuted, level: level)
      orb.set(state: state, tools: tools, isMuted: isMuted)
      orb.level = level
      if isStill { orb.rest() } else { orb.step(min(0.1, max(0, now - (last ?? now)))) }
      if isFinished && !isStill { orb.settle() }
      last = now
      model = orb
      return orb.scene(size, sharp: sharp)
    }
  }
}
