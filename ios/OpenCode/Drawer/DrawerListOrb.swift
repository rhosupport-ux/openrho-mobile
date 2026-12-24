import UIKit

/// Our dotted orb beside a session that works: the same drawing as in the
/// session (`RhoOrbModel`), painted by the row itself, 15 times a second and
/// only while the row is in a window. Under Reduce Motion it stands still.
final class DrawerListOrb: UIView {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private var orb = RhoOrbModel(state: .thinking)
  private var link: CADisplayLink?
  private var last: CFTimeInterval?

  var isWorking = false { didSet { if isWorking != oldValue { update() } } }
  var isStill = false { didSet { if isStill != oldValue { update() } } }
  var isMoving: Bool { link != nil }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isOpaque = false
    contentMode = .redraw
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: Self, _) in
      view.setNeedsDisplay()
    }
  }

  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    update()
  }

  override func tintColorDidChange() {
    super.tintColorDidChange()
    setNeedsDisplay()
  }

  private func update() {
    let moves = isWorking && !isStill && window != nil
    if moves, link == nil {
      last = nil
      let link = CADisplayLink(target: self, selector: #selector(tick))
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 20, preferred: 15)
      link.add(to: .main, forMode: .common)
      self.link = link
    } else if !moves {
      link?.invalidate()
      link = nil
    }
    if isStill { orb.rest() }
    if isWorking { setNeedsDisplay() }
  }

  @objc private func tick(_ link: CADisplayLink) {
    orb.step(min(0.1, max(0, link.timestamp - (last ?? link.timestamp))))
    last = link.timestamp
    setNeedsDisplay()
  }

  override func draw(_ rect: CGRect) {
    guard isWorking, let pen = UIGraphicsGetCurrentContext() else { return }
    let ink = UIColor.label.resolvedColor(with: traitCollection), ball = tintColor.resolvedColor(with: traitCollection)
    for mark in orb.scene(bounds.width, sharp: max(2, traitCollection.displayScale)) {
      guard case let .dot(x, y, radius, tone, alpha) = mark else { continue }
      pen.setBlendMode(tone == .cut ? .clear : .normal)
      pen.setFillColor((tone == .ball ? ball : ink).withAlphaComponent(alpha).cgColor)
      pen.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }
  }
}
