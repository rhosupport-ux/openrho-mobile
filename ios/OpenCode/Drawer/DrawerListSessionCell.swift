// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import UIKit

/// What a session cell does, as closures: the cell never holds a store.
struct DrawerListRowActions {
  var select: () -> Void
  var pressed: () -> Void
  var menu: () -> UIMenu
  var beginDrag: (any UIDragSession, UIView?) -> Void
  var lifted: (String?) -> Void
  var togglePin: () -> Void
  var rename: () -> Void
  var toggleRead: () -> Void
  var unhide: (() -> Void)? = nil
  var archive: () -> Void
  var delete: () -> Void
  var movePinUp: () -> Void
  var movePinDown: () -> Void
  /// Session List Options: Close on an Open row; nil elsewhere.
  var close: (() -> Void)? = nil
}

/// A drawer session row, laid out by hand. The project tile, the fading
/// title, the state (its symbol and words) under it, the unread dot, the selected
/// highlight and the time the reveal slides in all live in `slide`, which
/// the time reveal moves; the touch surface (`DrawerRowInteraction`'s row
/// view and coordinator: tap, hold menu, lift to pin or reorder) stays put
/// over the row, where `DrawerPinDrag` finds and moves this cell.
final class DrawerListSessionCell: UICollectionViewCell {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private let slide = UIView()
  private let fill = UIView()
  private let outline = CAShapeLayer()
  private let bar = UIView()
  private let tile = DrawerListProjectTile()
  private let title = DrawerListTitleView()
  private let dot = UIImageView()
  private let symbol = StateSymbolUIView()
  private let words = UILabel()
  private let time = UILabel()
  private let surface = DrawerRowInteraction.DrawerRowView()
  private var coordinator: DrawerRowInteraction.Coordinator?
  private let element = DrawerListRowAccessibilityView()
  /// The row as VoiceOver reads it.
  var accessibilityRow: UIView { element }
  /// The card-edge fade, on `contentView` so it stays
  /// put while `slide` moves through it: `edgeSlider` holds the opaque part
  /// and the ramp, and slides onto the edge; `edgeVeil` fades out above them
  /// as the fade gains strength.
  private let edgeMask = CALayer()
  private let edgeSlider = CALayer()
  private let edgeSolid = CALayer()
  private let edgeRamp = CAGradientLayer()
  private let edgeVeil = CALayer()
  private var revealOffset: CGFloat = 0

  private(set) var row: DrawerListRow?
  private var actions: DrawerListRowActions?
  /// The row's menu card stands in for it (`DrawerRowView.onHeld`).
  private var isHeld = false
  /// A drag's platter is a frozen copy the system drops without the
  /// raised surface going down: the row takes that surface over as the
  /// platter goes and fades it, so it never blinks off.
  private let landing = UIView()

  static let indicatorSize: CGFloat = 18

  override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.addSubview(slide)
    landing.layer.cornerCurve = .continuous
    landing.isUserInteractionEnabled = false
    landing.alpha = 0
    slide.addSubview(landing)
    fill.layer.cornerCurve = .continuous
    slide.addSubview(fill)
    outline.fillColor = nil
    outline.lineWidth = 1
    slide.layer.addSublayer(outline)
    bar.layer.cornerCurve = .continuous
    slide.addSubview(bar)
    slide.addSubview(tile)
    slide.addSubview(title)
    dot.contentMode = .center
    slide.addSubview(dot)
    symbol.isUserInteractionEnabled = false
    slide.addSubview(symbol)
    words.numberOfLines = 1
    slide.addSubview(words)
    time.numberOfLines = 1
    time.textColor = .secondaryLabel
    time.textAlignment = .right
    time.alpha = 0
    slide.addSubview(time)
    slide.accessibilityElementsHidden = true
    surface.accessibilityElementsHidden = true
    // A cell always reports as a Cell; the row's own view reports as a
    // Button, so VoiceOver and UI tests read a row as one. `surface` fills
    // it and takes its touches, so a touch on the Button lands in the
    // Button's own view (the tap audit checks this).
    element.isAccessibilityElement = true
    element.addSubview(surface)
    contentView.addSubview(element)
    surface.onHeld = { [weak self] held in self?.setHeld(held) }
    isAccessibilityElement = false
    edgeSolid.backgroundColor = UIColor.black.cgColor
    edgeRamp.colors = [UIColor.black.cgColor, UIColor.clear.cgColor]
    edgeRamp.startPoint = CGPoint(x: 0, y: 0.5)
    edgeRamp.endPoint = CGPoint(x: 1, y: 0.5)
    edgeVeil.backgroundColor = UIColor.black.cgColor
    for layer in [edgeSolid, edgeRamp, edgeVeil] { edgeSlider.addSublayer(layer) }
    edgeMask.addSublayer(edgeSlider)
    registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (cell: Self, _) in
      guard let row = cell.row, let actions = cell.actions else { return }
      cell.configure(row, actions: actions, pinDrag: cell.coordinator?.row.pinDrag, iconClient: cell.tile.client)
    }
  }

  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  override func prepareForReuse() {
    super.prepareForReuse()
    coordinator?.releaseHeldIfNotDragging()
    setHeld(false)
    tile.prepareForReuse()
    landing.layer.removeAllAnimations()
    landing.alpha = 0
  }

  func configure(_ row: DrawerListRow, actions: DrawerListRowActions, pinDrag: DrawerPinDrag?, iconClient: ProjectIconClient) {
    #if DEBUG
    if DrawerPerfProbe.isEnabled { DrawerPerfProbe.rowBodyEvaluations += 1 }
    #endif
    let previous = self.row
    // A row leaving this cell mid-hold or mid-drag ends it.
    if let previous, previous.session.id != row.session.id, let coordinator {
      coordinator.dismantle(surface)
    }
    self.row = row
    self.actions = actions
    tile.client = iconClient
    configureInteraction(row, actions: actions, pinDrag: pinDrag)

    let style = row.style
    let traits = traitCollection
    let emphasis = DrawerRowEmphasis(selected: row.selected, muted: row.muted, indicator: row.indicator)
    let weight = emphasis.weight(unread: style.unreadWeight, read: style.readWeight)
    let onTint = row.selected && style.row.selection == .tint
    let color: UIColor = if onTint {
      .white
    } else if row.muted {
      .secondaryLabel
    } else if emphasis == .active, style.unreadTone != .primary {
      style.unreadTone.uiColor
    } else {
      UIColor.label.withAlphaComponent(emphasis.opacity(increasedContrast: row.increasedContrast, readOpacity: style.readOpacity))
    }
    title.configure(
      text: row.session.title,
      font: DrawerListFonts.font(style.row.rowFont.uiTextStyle, weight: weight, traits: traits),
      color: color,
      fade: style.row.titleFade,
      time: row.time,
      reducedMotion: row.reducedMotion
    )

    if let project = row.shownProject {
      tile.isHidden = false
      tile.reducedMotion = row.reducedMotion
      tile.increasedContrast = row.increasedContrast
      let side = DrawerListProjectTile.side(base: style.row.projectIconSize, category: traits.preferredContentSizeCategory)
      tile.configure(project: project, server: row.server, muted: row.muted, side: side, style: style.row.projectTile)
    } else {
      tile.isHidden = true
    }

    time.font = DrawerListFonts.monospacedDigits(DrawerListFonts.font(.footnote, weight: .regular, traits: traits))
    time.text = row.time

    // The selected row's mark: the shipped fill, the accent behind it, an
    // outline, or a bar at its leading edge.
    let selection = row.selected ? style.row.selection : nil
    fill.layer.cornerRadius = style.cornerRadius
    fill.backgroundColor = switch selection {
    case .fill: UIColor.label.withAlphaComponent(style.row.selectionOpacity)
    case .tint: tintColor
    default: .clear
    }
    outline.isHidden = selection != .outline
    outline.strokeColor = UIColor.label.withAlphaComponent(min(style.row.selectionOpacity * 2.5, 1)).resolvedColor(with: traits).cgColor
    bar.isHidden = selection != .bar
    bar.backgroundColor = tintColor

    applyIndicator(row, animated: previous?.session.id == row.session.id)
    if previous?.session.id != row.session.id { isHeld = false }
    applyHidden()

    element.accessibilityIdentifier = "drawer-session-row-\(row.session.id)"
    element.accessibilityLabel = row.session.title
    element.accessibilityValue = row.accessibilityValue
    element.accessibilityTraits = row.selected ? [.button, .selected] : .button
    var custom: [UIAccessibilityCustomAction] = []
    if row.remote {
      // Another computer's chat: a tap opens it there, and nothing changes it from here.
      element.accessibilityTraits = .button
    } else {
      custom = [
        UIAccessibilityCustomAction(name: row.isPinnedSection ? "Unpin" : "Pin") { _ in actions.togglePin(); return true },
        UIAccessibilityCustomAction(name: "Rename") { _ in actions.rename(); return true },
        UIAccessibilityCustomAction(name: row.unread ? "Mark as Read" : "Mark as Unread") { _ in actions.toggleRead(); return true },
      ]
      if row.hidden, let unhide = actions.unhide {
        custom.append(UIAccessibilityCustomAction(name: "Unhide") { _ in unhide(); return true })
      }
      if !row.onlyChats {
        custom += [
          UIAccessibilityCustomAction(name: "Archive") { _ in actions.archive(); return true },
          UIAccessibilityCustomAction(name: "Delete") { _ in actions.delete(); return true },
        ]
      }
      if row.isPinnedSection {
        custom.append(UIAccessibilityCustomAction(name: "Move Up") { _ in actions.movePinUp(); return true })
        custom.append(UIAccessibilityCustomAction(name: "Move Down") { _ in actions.movePinDown(); return true })
      }
    }
    if row.closable, let close = actions.close {
      custom.append(UIAccessibilityCustomAction(name: "Close") { _ in close(); return true })
    }
    element.accessibilityCustomActions = custom
    element.activate = actions.select

    let reflow = previous?.session.id == row.session.id
      && (previous?.indicator == .unread) != (row.indicator == .unread) || (previous?.detail == nil) != (row.detail == nil)
    setNeedsLayout()
    // The title makes room for the status on the indicator's own spring.
    if reflow, window != nil, !row.reducedMotion {
      Motion.microIn.animate(reduceMotion: false) { self.layoutIfNeeded() }
    }
  }

  private func setHeld(_ held: Bool) {
    guard held != isHeld else { return }
    isHeld = held
    applyHidden()
  }

  /// The menu's card or a drag's platter stands in for the row while it's
  /// held or lifted; only one copy is ever on screen.
  private func applyHidden() {
    // At once, even inside UIKit's lift animation: a fading copy would trail
    // the drawer's lifted row (`DrawerLiftedRow`).
    UIView.performWithoutAnimation {
      slide.alpha = isHeld || row?.isLifted == true ? 0 : 1
    }
  }

  /// A drop has landed here (`DrawerPinDrag.completeDrop`). The commit runs
  /// without animations, so the fade starts on the next turn, by when the
  /// platter has gone.
  func land() {
    landing.layer.removeAllAnimations()
    guard window != nil, DrawerTunables.holdStyle.value != .flat else {
      landing.alpha = 0
      return
    }
    landing.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .secondarySystemBackground : .systemBackground }
    landing.alpha = 1
    DispatchQueue.main.async { [weak self] in
      guard let self, self.landing.alpha > 0 else { return }
      // The raised surface leaves on `swap`'s exit as the row shows.
      Motion.swap.animate(.exit, reduceMotion: false) {
        self.landing.alpha = 0
      }
    }
  }

  private func configureInteraction(_ row: DrawerListRow, actions: DrawerListRowActions, pinDrag: DrawerPinDrag?) {
    let interaction = DrawerRowInteraction(
      sessionID: row.session.id,
      reorderable: !row.remote,
      holdsMenu: !row.remote,
      pinDrag: row.remote ? nil : pinDrag,
      select: actions.select,
      pressed: { [weak self] in
        self?.symbol.press()
        actions.pressed()
      },
      menu: actions.menu,
      beginDrag: row.remote ? nil : actions.beginDrag,
      windowTarget: row.style.row.opensWindows && !row.remote
        ? SessionWindowTarget(serverID: row.server.persistenceID, sessionID: row.session.id) : nil,
      lifted: actions.lifted,
      reducedMotion: row.reducedMotion
    )
    surface.sessionID = row.session.id
    if let coordinator {
      coordinator.row = interaction
      return
    }
    let coordinator = DrawerRowInteraction.Coordinator(row: interaction)
    self.coordinator = coordinator
    DrawerRowInteraction.install(on: surface, coordinator: coordinator)
  }

  private func applyIndicator(_ row: DrawerListRow, animated: Bool) {
    let urgent = row.state?.name == .needsYou
    let ink: UIColor = row.selected && row.style.row.selection == .tint ? .white : urgent ? .label : .secondaryLabel
    words.font = Self.wordsFont(traitCollection)
    words.text = row.detail
    words.textColor = ink
    symbol.tintColor = ink
    symbol.isStill = row.reducedMotion
    // Another chat's state never draws itself as if this one's had changed.
    if !animated { symbol.name = nil }
    symbol.name = row.state?.symbol

    let config = UIImage.SymbolConfiguration(textStyle: .caption2)
    dot.image = UIImage(systemName: "circle.fill", withConfiguration: config)?.withRenderingMode(.alwaysTemplate)
    dot.tintColor = ThemePalette.uiSignal
    let change = { self.dot.alpha = row.indicator == .unread ? 1 : 0 }
    // The dot arrives on `Motion.microIn` and leaves on `microOut`,
    // cross-fading (`Motion.reduced`) under Reduce Motion.
    if animated, window != nil {
      Motion.microIn.animate(row.indicator == .unread ? .enter : .exit, reduceMotion: row.reducedMotion, animations: change)
    } else {
      change()
    }
  }

  private static func wordsFont(_ traits: UITraitCollection) -> UIFont {
    DrawerListFonts.font(.caption1, weight: .regular, traits: traits)
  }

  /// The small line under the title.
  private static func wordsHeight(_ traits: UITraitCollection) -> CGFloat { ceil(wordsFont(traits).lineHeight) }

  /// The time reveal: the row slides toward the card, its time riding in on
  /// the leading side. Under Reduce Motion the row
  /// stays put and the title cross-fades into the time.
  func applyReveal(offset: CGFloat, progress: CGFloat) {
    let reduced = row?.reducedMotion ?? false
    slide.transform = reduced || offset == 0 ? .identity : CGAffineTransform(translationX: offset, y: 0)
    time.alpha = reduced ? 0 : progress
    title.applyReveal(progress: progress)
    revealOffset = reduced ? 0 : offset
    updateEdgeMask()
  }

  /// The whole row (icon, title, status, selected fill) fades out over the
  /// last `titleFade` points before its resting trailing edge, the card's,
  /// instead of being cut off there. The slide is a plain translation, so the card is on the right in either
  /// layout direction. The mask goes on with the first point of slide and
  /// off when the row is back at exactly zero (the release spring's settle);
  /// a new mask starts at no strength and eases in on `Motion.swap`, and
  /// its ramp starts `titleFade` past the edge and slides onto it over the
  /// first `revealFadeRamp` points. Per frame only the slider's position
  /// changes.
  private func updateEdgeMask() {
    guard let row, revealOffset != 0 else {
      if contentView.layer.mask != nil { contentView.layer.mask = nil }
      return
    }
    let style = row.style
    let fade = max(style.row.titleFade, 0.5)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let shift = fade * min(max(revealOffset, 0) / max(style.row.revealFadeRamp, 1), 1)
    edgeSlider.transform = CATransform3DMakeTranslation(-shift, 0, 0)
    if contentView.layer.mask !== edgeMask {
      layoutEdgeMask()
      contentView.layer.mask = edgeMask
      edgeVeil.opacity = 0
      edgeVeil.add(Motion.swap.caFade(from: 1, to: 0, reduceMotion: false), forKey: "strength")
    }
    CATransaction.commit()
  }

  /// Fixed in the cell: from `DrawerTimeReveal.fadeGutter` before the row (so
  /// the revealed time shows) to `titleFade` past its trailing edge.
  private func layoutEdgeMask() {
    guard let row else { return }
    let style = row.style
    let fade = max(style.row.titleFade, 0.5)
    let bounds = contentView.bounds
    let rowMaxX = bounds.width - style.rowEdge
    let minX = -DrawerTimeReveal.fadeGutter
    let width = rowMaxX + fade - minX
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    edgeMask.frame = CGRect(x: minX, y: 0, width: width, height: bounds.height)
    // Bounds and position, not frame: the slider is translated mid-reveal,
    // and setting its frame would fold that translation into its position.
    edgeSlider.bounds = edgeMask.bounds
    edgeSlider.position = CGPoint(x: edgeMask.bounds.midX, y: edgeMask.bounds.midY)
    edgeSolid.frame = CGRect(x: 0, y: 0, width: width - fade, height: bounds.height)
    edgeRamp.frame = CGRect(x: width - fade, y: 0, width: fade, height: bounds.height)
    edgeVeil.frame = edgeMask.bounds
    CATransaction.commit()
  }

  // MARK: Layout

  /// The row's height at this width: its minimum, or its content's at large
  /// text, plus the gap between rows.
  static func height(for row: DrawerListRow, traits: UITraitCollection) -> CGFloat {
    let style = row.style
    let font = DrawerListFonts.font(style.row.rowFont.uiTextStyle, weight: row.selected ? .semibold : .regular, traits: traits)
    var line = ceil(font.lineHeight)
    if row.shownProject != nil {
      line = max(line, DrawerListProjectTile.side(base: style.row.projectIconSize, category: traits.preferredContentSizeCategory))
    }
    if row.detail != nil { line += wordsHeight(traits) + 4 }
    return max(style.rowHeight, line) + style.row.rowGap
  }

  override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
    guard let row else { return attributes }
    let fitted = attributes.copy() as! UICollectionViewLayoutAttributes
    fitted.size.height = Self.height(for: row, traits: traitCollection)
    return fitted
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let row else { return }
    if contentView.layer.mask === edgeMask { layoutEdgeMask() }
    let style = row.style
    let bounds = contentView.bounds
    let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
    let rowFrame = CGRect(
      x: style.rowEdge, y: style.row.rowGap / 2,
      width: max(0, bounds.width - style.rowEdge * 2), height: max(0, bounds.height - style.row.rowGap)
    )
    // `slide` moves with the reveal by transform only; never re-frame it
    // under a transform.
    let transform = slide.transform
    slide.transform = .identity
    slide.frame = rowFrame
    slide.transform = transform
    element.frame = rowFrame
    surface.frame = element.bounds

    let width = rowFrame.width
    let height = rowFrame.height
    func place(_ view: UIView, _ frame: CGRect) {
      view.frame = rtl ? CGRect(x: width - frame.maxX, y: frame.minY, width: frame.width, height: frame.height) : frame
    }
    fill.frame = CGRect(origin: .zero, size: rowFrame.size)
    landing.frame = fill.frame
    landing.layer.cornerRadius = DrawerMetrics.rowCornerRadius
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    outline.frame = fill.frame
    outline.path = UIBezierPath(roundedRect: fill.frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: max(style.cornerRadius - 0.5, 0)).cgPath
    CATransaction.commit()
    place(bar, CGRect(x: 0, y: 10, width: 3, height: max(0, height - 20)))
    bar.layer.cornerRadius = 1.5

    let lineHeight = max(title.lineHeight, tile.isHidden ? 0 : tile.side)
    let wordsHeight = row.detail == nil ? 0 : Self.wordsHeight(traitCollection)
    let middle = height / 2
    let lineMidY = middle - wordsHeight / 2

    var x = style.textInset
    if !tile.isHidden {
      place(tile, CGRect(x: x, y: middle - tile.side / 2, width: tile.side, height: tile.side))
      x += tile.side + style.row.projectIconGap
    }
    let indicator = Self.indicatorSize
    let statusInset = row.indicator == .unread ? indicator + style.row.statusGap : 0
    let titleMaxX = width - style.trailingInset - statusInset
    place(title, CGRect(x: x, y: lineMidY - lineHeight / 2, width: max(0, titleMaxX - x), height: lineHeight))
    place(dot, CGRect(x: width - style.trailingInset - indicator, y: middle - indicator / 2, width: indicator, height: indicator))
    let side = wordsHeight
    let wordsY = lineMidY + lineHeight / 2
    place(symbol, CGRect(x: x, y: wordsY, width: side, height: side))
    let wordsX = row.state?.symbol == nil ? x : x + side + 4
    place(words, CGRect(x: wordsX, y: wordsY, width: max(0, titleMaxX - wordsX), height: wordsHeight))

    // Right-aligned in the gutter the slide opens, `spacing` before the row.
    let timeSize = time.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: height))
    place(time, CGRect(x: -DrawerTimeReveal.spacing - timeSize.width, y: (height - timeSize.height) / 2, width: timeSize.width, height: timeSize.height))
  }
}

/// The session row as VoiceOver and UI tests see it: one Button over the
/// row, with its state as the value and the menu's actions as custom actions.
final class DrawerListRowAccessibilityView: UIView {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  var activate: (() -> Void)?

  override func accessibilityActivate() -> Bool {
    activate?()
    return activate != nil
  }
}
