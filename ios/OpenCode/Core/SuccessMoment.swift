import SwiftUI

/// What the moment stands for. The words are the caller's: "Connected to Studio", never a bare "Success".
nonisolated enum SuccessState: Equatable, Sendable {
  /// `done` of `total` real steps are behind us, the last of which is the success itself.
  case connecting(words: String, done: Int, of: Int)
  case connected(words: String)
  /// `words` say why, and what to do now.
  case failed(words: String)

  var words: String {
    switch self {
    case let .connecting(words, _, _), let .connected(words), let .failed(words): words
    }
  }

  var hasFailed: Bool { if case .failed = self { true } else { false } }
}

/// How much a success is worth: big for a first, small for every later one.
nonisolated enum Celebration: Equatable, Sendable { case big, small }

/// One moment as it runs: the timeline, and the confetti once the circle has closed.
@MainActor @Observable
final class SuccessRun {
  private(set) var timeline: SuccessTimeline?
  private(set) var confetti: Confetti?
  private(set) var hasSucceeded = false
  /// The circle has closed: the tap, the confetti and the words come now.
  private(set) var hasChecked = false
  /// Whether anything is drawn anew each frame.
  private(set) var isMoving = false
  @ObservationIgnored private var hasFinished = false
  @ObservationIgnored private let celebration: Celebration
  @ObservationIgnored private let colors: Int
  @ObservationIgnored private let now: () -> Double
  @ObservationIgnored private let sleep: (Double) async throws -> Void

  init(
    celebration: Celebration, colors: Int,
    now: @escaping () -> Double = { Date.timeIntervalSinceReferenceDate },
    // motion-allow: sleep-visual-timer -- the check, its tap and the next screen come at the timeline's own times
    sleep: @escaping (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
  ) {
    self.celebration = celebration
    self.colors = colors
    self.now = now
    self.sleep = sleep
  }

  nonisolated deinit {}

  /// Plays `state` to its end. Called again whenever it, or whether anybody can see it, changes.
  func play(
    _ state: SuccessState, isVisible: Bool, reduceMotion: Bool,
    announce: (_ words: String, _ urgent: Bool) -> Void, finished: () -> Void
  ) async {
    let time = now()
    var next = timeline ?? SuccessTimeline(startedAt: time)
    let hadFailed = next.hasFailed
    switch state {
    case let .connecting(_, done, total): next.step(done, of: total, at: time)
    case .failed: next.fail(at: time)
    // Nobody should miss it: the moment waits until the app is in front.
    case .connected: if isVisible { next.succeed(at: time) } else { next.hold(at: time) }
    }
    timeline = next
    hasSucceeded = next.succeededAt != nil
    if next.hasFailed, !hadFailed { announce(state.words, true) }
    isMoving = !reduceMotion
    guard let checkedAt = next.checkedAt, let leavesAt = next.leavesAt else {
      if await waited(until: next.restsAt) { isMoving = false }
      return
    }
    if !reduceMotion { guard await waited(until: checkedAt) else { return } }
    if !hasChecked {
      if !reduceMotion { confetti = celebration == .big ? .fall(colors: colors, seed: 7) : .burst(colors: colors, seed: 7) }
      hasChecked = true
      announce(state.words, false)
    }
    guard await waited(until: max(next.restsAt, checkedAt + (confetti?.lasts ?? 0))) else { return }
    isMoving = false
    if await waited(until: leavesAt) { finish(finished) }
  }

  /// The next screen, once: by itself, or sooner by a tap after the success.
  func finish(_ finished: () -> Void) {
    guard hasSucceeded, !hasFinished else { return }
    hasFinished = true
    finished()
  }

  /// False when something else began in the meantime.
  private func waited(until time: Double) async -> Bool {
    let left = time - now()
    if left > 0, (try? await sleep(left)) == nil { return false }
    return !Task.isCancelled
  }
}

/// "It worked", the one way the app says it: the circle forms with the real
/// steps, closes on a proven connection, gets its check and a light tap, and stays
/// about a second and a half (`SuccessTimeline`). Confetti falls over the whole
/// area for a first and bursts out of the check for later ones (`Celebration`).
/// Save the connection at once; only the next screen waits for `onFinished`, which
/// a tap brings sooner once it succeeded. A failure leaves the circle open and
/// says why. Never for a switch, a save or a tap.
struct SuccessMoment: View {
  let state: SuccessState
  let celebration: Celebration
  var markSize: CGFloat = 88
  let onFinished: () -> Void
  @State private var run: SuccessRun
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase

  static let pieces: [Color] = [
    ThemePalette.accent, .orange, ThemePalette.syntaxString, ThemePalette.syntaxNumber, ThemePalette.syntaxType,
  ]

  init(state: SuccessState, celebration: Celebration, markSize: CGFloat = 88, onFinished: @escaping () -> Void) {
    self.state = state
    self.celebration = celebration
    self.markSize = markSize
    self.onFinished = onFinished
    _run = State(initialValue: SuccessRun(celebration: celebration, colors: Self.pieces.count))
  }

  var body: some View {
    TimelineView(.animation(paused: !run.isMoving)) { context in
      // At rest the moment is wherever it was going.
      let time = run.isMoving ? context.date.timeIntervalSinceReferenceDate : .infinity
      ZStack {
        VStack(spacing: 20) {
          SuccessMark(
            frame: run.timeline?.frame(at: time, reduceMotion: reduceMotion) ?? .init(circle: 0, check: 0, scale: 1),
            line: state.hasFailed ? .red : ThemePalette.accent
          )
          .frame(width: markSize, height: markSize)
          .overlay {
            if celebration == .small { pieces(at: time).frame(width: markSize * 3, height: markSize * 3) }
          }
          Text(state.words)
            .font(.headline)
            .foregroundStyle(ThemePalette.text)
            .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        if celebration == .big { pieces(at: time) }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .haptic(.success, trigger: run.hasChecked)
    .overlay {
      // Only once it succeeded: before that a tap belongs to what is underneath, and ends nothing.
      if run.hasSucceeded {
        Color.clear.contentShape(.rect).onTapGesture { run.finish(onFinished) }.accessibilityHidden(true)
      }
    }
    .task(id: Moment(state: state, isVisible: scenePhase == .active, reduceMotion: reduceMotion)) {
      await run.play(
        state, isVisible: scenePhase == .active, reduceMotion: reduceMotion,
        announce: { words, urgent in
          var spoken = AttributedString(words)
          spoken.accessibilitySpeechAnnouncementPriority = urgent ? .high : .default
          AccessibilityNotification.Announcement(spoken).post()
        },
        finished: onFinished
      )
    }
  }

  @ViewBuilder private func pieces(at time: Double) -> some View {
    if let confetti = run.confetti, let checkedAt = run.timeline?.checkedAt {
      ConfettiView(confetti: confetti, time: time - checkedAt, colors: Self.pieces)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  private struct Moment: Equatable {
    let state: SuccessState
    let isVisible: Bool
    let reduceMotion: Bool
  }
}

/// The circle and the check, in the house's own 24-unit square (rhobear-design `successMark`).
struct SuccessMark: View {
  let frame: SuccessTimeline.Frame
  var line: Color = ThemePalette.accent

  var body: some View {
    Canvas { context, size in
      let side = min(size.width, size.height) / 1.08
      let unit = side / 24
      let width = side * 0.07
      context.translateBy(x: size.width / 2, y: size.height / 2)
      context.scaleBy(x: frame.scale, y: frame.scale)
      context.translateBy(x: -side / 2, y: -side / 2)
      let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
      let circle = Path { path in
        path.addArc(
          center: CGPoint(x: side / 2, y: side / 2), radius: (side - width) / 2,
          startAngle: .degrees(-90), endAngle: .degrees(270), clockwise: false
        )
      }
      context.stroke(circle, with: .color(ThemePalette.border), lineWidth: width)
      if frame.circle > 0 { context.stroke(circle.trimmedPath(from: 0, to: frame.circle), with: .color(line), style: style) }
      if frame.check > 0 {
        let check = Path { path in
          path.move(to: CGPoint(x: 7 * unit, y: 12.4 * unit))
          path.addLine(to: CGPoint(x: 10.3 * unit, y: 15.7 * unit))
          path.addLine(to: CGPoint(x: 17.2 * unit, y: 8.8 * unit))
        }
        context.stroke(check.trimmedPath(from: 0, to: frame.check), with: .color(line), style: style)
      }
    }
    .accessibilityHidden(true)
  }
}

/// The big confetti once, over whatever it is laid on, where a screen of its own says "it worked"
/// (the phone paired). Not under Reduce Motion, and it stops drawing when the last piece is out.
struct ConfettiFall: View {
  @State private var start = Date.now
  @State private var isOver = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let confetti = Confetti.fall(colors: SuccessMoment.pieces.count, seed: 7)

  var body: some View {
    if !reduceMotion, !isOver {
      TimelineView(.animation) { context in
        ConfettiView(confetti: Self.confetti, time: context.date.timeIntervalSince(start), colors: SuccessMoment.pieces)
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .task {
        // motion-allow: sleep-visual-timer -- the last piece is out of the window at the confetti's own time
        try? await Task.sleep(for: .seconds(Self.confetti.lasts))
        isOver = true
      }
    }
  }
}

struct ConfettiView: View {
  let confetti: Confetti
  let time: Double
  let colors: [Color]

  var body: some View {
    Canvas { context, size in
      for piece in confetti.pieces {
        guard let place = piece.place(at: time, width: size.width, height: size.height) else { continue }
        var bit = context
        bit.opacity = place.opacity
        bit.translateBy(x: place.x, y: place.y)
        bit.rotate(by: .degrees(place.turn))
        bit.fill(Path(CGRect(x: -2.5, y: -4.5, width: 5, height: 9)), with: .color(colors[piece.color]))
      }
    }
  }
}
