import SwiftUI
import UIKit

/// One hand-drawn state symbol. A new state draws itself stroke by stroke and
/// makes its small movement; "works" moves for as long as it stands. The
/// system runs the movements, so a long list costs nothing per frame.
final class StateSymbolUIView: UIView {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private var parts: [(holder: CALayer, ink: CAShapeLayer, pen: CAShapeLayer, ms: Double)] = []
  private static var paths: [String: CGPath] = [:]
  private var drawnSize: CGFloat = 0

  /// Which hand-drawn set: the states, or the step signs. Set before `name`.
  var drawings: StateSymbolDrawings? = .shared
  /// Draws itself on arrival even where it is the first one shown.
  var drawsOnArrival = false
  var name: String? { didSet { if name != oldValue { build(arrives: drawsOnArrival || (oldValue != nil && window != nil)) } } }
  var isStill = false { didSet { if isStill != oldValue { build(arrives: false) } } }

  var isMoving: Bool {
    parts.contains { $0.holder.animationKeys()?.isEmpty == false || $0.pen.animationKeys()?.isEmpty == false }
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isOpaque = false
    isAccessibilityElement = false
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: Self, _) in view.paint() }
    // Leaving the app ends every layer animation.
    NotificationCenter.default.addObserver(self, selector: #selector(cameBack), name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  @objc private func cameBack() { keepMoving(after: 0) }

  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.width != drawnSize { build(arrives: false) }
  }

  /// Leaving the window ends a layer's animations.
  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { keepMoving(after: 0) }
  }

  override func tintColorDidChange() {
    super.tintColorDidChange()
    paint()
  }

  private var drawing: StateSymbolDrawings.Drawing? {
    name.flatMap { drawings?.drawing($0, size: bounds.width) }
  }

  private func build(arrives: Bool) {
    for part in parts { part.holder.removeFromSuperlayer() }
    parts = []
    drawnSize = bounds.width
    guard let all = drawings, let drawing, bounds.width > 0 else { return }
    let scale = bounds.width / all.box
    var toSize = CGAffineTransform(scaleX: scale, y: scale)
    let cut = all.cut(size: bounds.width).rawValue
    for (index, stroke) in drawing.strokes.enumerated() {
      let holder = CALayer(), ink = CAShapeLayer(), pen = CAShapeLayer()
      holder.frame = bounds
      ink.frame = holder.bounds
      ink.path = Self.path("\(name ?? "") \(cut) \(index) ink", stroke.ink).copy(using: &toSize)
      pen.frame = holder.bounds
      pen.path = Self.path("\(name ?? "") \(cut) \(index) line", stroke.d).copy(using: &toSize)
      pen.fillColor = nil
      pen.strokeColor = UIColor.black.cgColor
      pen.lineWidth = (all.reveal[cut] ?? 4) * scale
      pen.lineCap = .round
      pen.lineJoin = .round
      holder.addSublayer(ink)
      layer.addSublayer(holder)
      parts.append((holder, ink, pen, stroke.ms))
    }
    paint()
    if arrives { play() } else { keepMoving(after: 0) }
  }

  private static func path(_ key: String, _ d: String) -> CGPath {
    if let known = paths[key] { return known }
    let made = StateSymbolDrawings.path(d)
    paths[key] = made
    return made
  }

  private func paint() {
    let own: UIColor? = switch name.flatMap({ drawings?.colour[$0] }) {
    case "--rb-amber": ThemePalette.uiWaiting
    case "--rb-red": ThemePalette.uiStopped
    default: nil
    }
    let ink = (own ?? tintColor).resolvedColor(with: traitCollection).cgColor
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for part in parts { part.ink.fillColor = ink }
    CATransaction.commit()
  }

  /// The pen draws it once, then it makes its own small movement.
  func play() {
    guard !isStill, window != nil, let all = drawings, let drawing else { return }
    stop()
    var at = 0.0
    for part in parts {
      let pen = CABasicAnimation(keyPath: "strokeEnd")
      pen.fromValue = 0
      pen.toValue = 1
      let ink = CABasicAnimation(keyPath: "opacity")
      ink.fromValue = 0
      ink.toValue = 1
      ink.duration = 0.001
      // Hidden until its turn, or a round cap leaves a dot.
      part.ink.mask = part.pen
      add([pen, ink], to: part.pen, ms: part.ms, delay: at, key: "draw")
      at += part.ms + all.draw.gap
    }
    for move in drawing.hover { run(move, delay: at, times: move.times ?? 1, key: "move") }
    let rest = drawing.hover.map { ($0.after ?? 0) + $0.ms * ($0.times ?? 1) }.max() ?? 0
    keepMoving(after: at + rest)
  }

  /// A short sink and spring under the finger.
  func press() {
    guard !isStill, let press = drawings?.press else { return }
    UIView.animate(withDuration: press.ms / 1000, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
      self.transform = CGAffineTransform(scaleX: press.scale, y: press.scale)
    } completion: { _ in
      UIView.animate(springDuration: 0.35, bounce: 0.5, options: .allowUserInteraction) { self.transform = .identity }
    }
  }

  private func stop() {
    for part in parts {
      part.holder.removeAllAnimations()
      part.pen.removeAllAnimations()
    }
  }

  private func keepMoving(after delay: Double) {
    guard !isStill, window != nil, let drawing else { return }
    for move in drawing.always ?? [] { run(move, delay: delay, times: .infinity, key: "always") }
  }

  private func run(_ move: StateSymbolDrawings.Move, delay: Double, times: Double, key: String) {
    guard let all = drawings else { return }
    let scale = bounds.width / all.box
    for index in move.strokes where parts.indices.contains(index) {
      let part = parts[index]
      if move.kind == "redraw" {
        let pen = CAKeyframeAnimation(keyPath: "strokeEnd")
        pen.values = [0, 1, 1]
        pen.keyTimes = [0, 0.7, 1]
        pen.timingFunctions = [Self.ease, Self.ease]
        let ink = CAKeyframeAnimation(keyPath: "opacity")
        ink.values = [1, 1, times.isInfinite ? 0 : 1]
        ink.keyTimes = [0, 0.92, 1]
        part.ink.mask = part.pen
        add([pen, ink], to: part.pen, ms: move.ms, delay: delay + (move.after ?? 0), times: times, key: key)
        continue
      }
      guard let poses = all.poses[move.kind] else { continue }
      let about = move.about.map { CGPoint(x: $0[0] * scale, y: $0[1] * scale) } ?? CGPoint(x: bounds.midX, y: bounds.midY)
      let place = CAKeyframeAnimation(keyPath: "transform")
      place.values = poses.map { pose -> NSValue in
        // The layer turns about its middle; the hand turns about its wrist.
        let turn = pose.turn * (move.turn ?? 0) * .pi / 180
        let arm = CGPoint(x: about.x - bounds.midX, y: about.y - bounds.midY)
        var whole = CATransform3DMakeTranslation(
          pose.x * (move.x ?? 0) * scale + arm.x, pose.y * (move.y ?? 0) * scale + arm.y, 0
        )
        whole = CATransform3DRotate(whole, turn, 0, 0, 1)
        return NSValue(caTransform3D: CATransform3DTranslate(whole, -arm.x, -arm.y, 0))
      }
      let ink = CAKeyframeAnimation(keyPath: "opacity")
      ink.values = poses.map(\.opacity)
      for animation in [place, ink] {
        animation.keyTimes = poses.map { NSNumber(value: $0.time) }
        animation.timingFunctions = Array(repeating: Self.ease, count: max(0, poses.count - 1))
      }
      add([place, ink], to: part.holder, ms: move.ms, delay: delay + (move.after ?? 0), times: times, key: key)
    }
  }

  private func add(_ animations: [CAAnimation], to layer: CALayer, ms: Double, delay: Double, times: Double = 1, key: String) {
    let group = CAAnimationGroup()
    for animation in animations where animation.duration == 0 { animation.duration = ms / 1000 }
    group.animations = animations
    group.duration = ms / 1000
    group.repeatCount = times.isInfinite ? .infinity : Float(times)
    group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay / 1000
    group.fillMode = key == "draw" ? .backwards : .removed
    if key == "draw" {
      group.timingFunction = nil
      for case let pen as CABasicAnimation in animations where pen.keyPath == "strokeEnd" { pen.timingFunction = Self.ease }
      for case let ink as CABasicAnimation in animations where ink.keyPath == "opacity" { ink.fillMode = .both }
    }
    layer.add(group, forKey: key)
  }

  private static let ease = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
}

/// The symbol for SwiftUI. Its words stand beside it, so it is silent for VoiceOver.
struct StateSymbolView: View {
  let state: AgentState
  @ScaledMetric private var size: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(_ state: AgentState, size: CGFloat = 18, relativeTo style: Font.TextStyle = .subheadline) {
    self.state = state
    _size = ScaledMetric(wrappedValue: size, relativeTo: style)
  }

  var body: some View {
    if let symbol = state.symbol {
      Representable(name: symbol, isStill: reduceMotion)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
  }

  private struct Representable: UIViewRepresentable {
    var name: String
    var isStill: Bool

    func makeUIView(context: Context) -> StateSymbolUIView { StateSymbolUIView() }
    func updateUIView(_ view: StateSymbolUIView, context: Context) {
      view.isStill = isStill
      view.name = name
    }
  }
}

/// The symbol and its one or two words.
struct AgentStateLabel: View {
  let state: AgentState

  var body: some View {
    HStack(spacing: 6) {
      StateSymbolView(state)
      Text(state.words)
        .lineLimit(1)
    }
    .font(.subheadline)
    .foregroundStyle(state.name == .needsYou ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
    .tint(Color(uiColor: .secondaryLabel))
    .accessibilityElement(children: .combine)
  }
}
