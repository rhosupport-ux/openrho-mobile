import SwiftUI
import UIKit

/// Grey shapes in the form of what is coming, in place of a turning circle, while a list, a page
/// or a session is read for the first time. Never over something old that can be shown at once.
///
/// One timing with OpenRho on the computer: nothing for the first 250 ms, so a fast answer never
/// flashes; in over 200 ms; a soft light in reading direction every 1.8 s. Reduce Motion keeps the
/// wait and stands still.
nonisolated enum LoadingShapes {
  static let wait = 0.25
  // motion-allow: literal-timing -- one timing with the desktop's grey rows (its load-machine.ts and view.css)
  static let fadeIn = 0.2
  static let sweepPeriod = 1.8

  /// The bars' lengths, as fractions of their place, in turn.
  static let lengths: [CGFloat] = [0.72, 0.54, 0.8, 0.46, 0.64]
}

/// One grey bar with the light over it. It fills `fraction` of its width, from the leading edge or the trailing one.
final class LoadingBarView: UIView {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private let bar = UIView()
  private let sweep = CAGradientLayer()
  private var fraction: CGFloat = 1
  private var isTrailing = false
  private var reducedMotion = false
  private var wait = LoadingShapes.wait
  private var hasAppeared = false
  private var swept: (width: CGFloat, isRightToLeft: Bool) = (0, false)
  private lazy var sweeping = RenderServerLoop(layer: sweep, key: "sweep") { [weak self] in
    guard let self, bar.bounds.width > 0 else { return nil }
    let travel = effectiveUserInterfaceLayoutDirection == .rightToLeft ? -bar.bounds.width : bar.bounds.width
    let animation = CABasicAnimation(keyPath: "transform.translation.x")
    animation.fromValue = -travel
    animation.toValue = travel
    animation.duration = LoadingShapes.sweepPeriod
    animation.timingFunction = CAMediaTimingFunction(name: .linear)
    return animation
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    bar.layer.cornerCurve = .continuous
    bar.clipsToBounds = true
    bar.layer.addSublayer(sweep)
    sweep.startPoint = CGPoint(x: 0, y: 0.5)
    sweep.endPoint = CGPoint(x: 1, y: 0.5)
    sweep.locations = [0.3, 0.5, 0.7]
    addSubview(bar)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    applyColors()
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in view.applyColors() }
  }

  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  /// - Parameter wait: seconds until it shows; 0 where the person's own tap emptied the place.
  func configure(fraction: CGFloat = 1, isTrailing: Bool = false, cornerRadius: CGFloat = 6, reducedMotion: Bool, wait: Double = LoadingShapes.wait) {
    self.fraction = fraction
    self.isTrailing = isTrailing
    self.reducedMotion = reducedMotion
    self.wait = wait
    swept = (0, false)
    bar.layer.cornerRadius = cornerRadius
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let isRightToLeft = effectiveUserInterfaceLayoutDirection == .rightToLeft
    let width = bounds.width * fraction
    bar.frame = CGRect(x: isTrailing != isRightToLeft ? bounds.width - width : 0, y: 0, width: width, height: bounds.height)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    sweep.frame = CGRect(x: -width, y: 0, width: width * 3, height: bounds.height)
    CATransaction.commit()
    sweeping.isEnabled = !reducedMotion && width > 0
    guard swept != (width, isRightToLeft) else { return }
    swept = (width, isRightToLeft)
    sweeping.restart()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    sweeping.windowChanged(window)
    guard window != nil, !hasAppeared else { return }
    hasAppeared = true
    guard wait > 0 else { return }
    let appear = CABasicAnimation(keyPath: "opacity")
    appear.fromValue = 0
    appear.toValue = 1
    appear.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + wait
    appear.duration = reducedMotion ? 0.01 : LoadingShapes.fadeIn
    appear.timingFunction = CAMediaTimingFunction(name: .easeOut)
    appear.fillMode = .backwards
    layer.add(appear, forKey: "appear")
  }

  /// A cell put to another use waits again.
  func prepareForReuse() {
    hasAppeared = false
    layer.removeAnimation(forKey: "appear")
  }

  private func applyColors() {
    bar.backgroundColor = UIColor.tertiarySystemFill.resolvedColor(with: traitCollection)
    let shine = UIColor.quaternarySystemFill.resolvedColor(with: traitCollection)
    sweep.colors = [UIColor.clear.cgColor, shine.cgColor, UIColor.clear.cgColor]
  }
}

private struct LoadingBar: UIViewRepresentable {
  var fraction: CGFloat
  var isTrailing = false
  var cornerRadius: CGFloat = 6
  var wait = LoadingShapes.wait
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeUIView(context: Context) -> LoadingBarView {
    let view = LoadingBarView()
    configure(view)
    return view
  }

  func updateUIView(_ view: LoadingBarView, context: Context) { configure(view) }

  private func configure(_ view: LoadingBarView) {
    view.configure(fraction: fraction, isTrailing: isTrailing, cornerRadius: cornerRadius, reducedMotion: reduceMotion, wait: wait)
  }
}

/// Rows of a `List` that are still being read: one real row each, so nothing jumps when they arrive.
struct LoadingRows: View {
  var count = 3
  /// What VoiceOver says, once.
  var label = "Loading"

  var body: some View {
    ForEach(0..<count, id: \.self) { index in
      LoadingRow(index: index, label: index == 0 ? label : nil)
    }
  }
}

private struct LoadingRow: View {
  var index: Int
  var label: String?
  @ScaledMetric(relativeTo: .body) private var height: CGFloat = 12

  var body: some View {
    LoadingBar(fraction: LoadingShapes.lengths[index % LoadingShapes.lengths.count])
      .frame(height: height)
      .frame(maxWidth: .infinity, minHeight: 22)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(label ?? "")
      .accessibilityHidden(label == nil)
  }
}

/// A whole page that is still being read, from its top.
struct LoadingPage: View {
  var count = 6
  var label = "Loading"

  var body: some View {
    VStack(spacing: 22) {
      ForEach(0..<count, id: \.self) { LoadingRow(index: $0) }
    }
    .padding(.horizontal, 20)
    .padding(.top, 24)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
  }
}

/// A session that is still being read: what the person wrote at the trailing edge, an answer below it, twice.
/// It doesn't wait or fade by itself: `MarkLoadingView` does, from when the load began, so a cell
/// drawn again doesn't start over.
struct LoadingSession: View {
  var body: some View {
    VStack(spacing: 28) {
      ForEach([0.62, 0.44] as [CGFloat], id: \.self) { asked in
        LoadingBar(fraction: asked, isTrailing: true, cornerRadius: 18, wait: 0)
          .frame(height: 40)
        VStack(spacing: 12) {
          ForEach([0.92, 0.8, 0.5] as [CGFloat], id: \.self) { line in
            LoadingBar(fraction: line, wait: 0)
              .frame(height: 12)
          }
        }
      }
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Loading session")
  }
}
