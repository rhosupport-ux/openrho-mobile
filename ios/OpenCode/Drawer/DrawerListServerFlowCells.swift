import SwiftUI
import UIKit

/// A row's place while its server is read for the first time or, in Server Flow, while the server
/// picked answers: a grey bar of a title's length (`LoadingBarView`).
final class DrawerListGhostCell: UICollectionViewCell {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private let bar = LoadingBarView()
  private var style = DrawerListStyle()

  override init(frame: CGRect) {
    super.init(frame: frame)
    contentView.addSubview(bar)
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

  override func prepareForReuse() {
    super.prepareForReuse()
    bar.prepareForReuse()
  }

  /// - Parameter waits: a first read may be over before anyone sees it. A tap on another server shows it at once.
  func configure(index: Int, style: DrawerListStyle, reducedMotion: Bool, waits: Bool) {
    self.style = style
    bar.configure(
      fraction: LoadingShapes.lengths[index % LoadingShapes.lengths.count], reducedMotion: reducedMotion,
      wait: waits ? LoadingShapes.wait : 0
    )
    setNeedsLayout()
  }

  override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
    let fitted = attributes.copy() as! UICollectionViewLayoutAttributes
    fitted.size.height = style.rowHeight + style.row.rowGap
    return fitted
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let leading = style.rowEdge + style.textInset
    let available = max(contentView.bounds.width - leading - style.trailingInset - style.rowEdge, 0)
    bar.frame = CGRect(x: leading, y: (contentView.bounds.height - style.row.rowGap - 12) / 2, width: available, height: 12)
  }
}

/// Server Flow: the note left after a switch went back on its own, with the
/// way to try again (or pair again, for a sign-in it refused).
struct DrawerServerNoteRow: View {
  let note: ServerSwitchNote
  let style: DrawerListStyle
  let onAction: () -> Void

  private var tint: Color {
    switch note.reason {
    case .timedOut: .secondary
    case .unreachable: ThemePalette.stopped
    case .signInFailed: ThemePalette.waiting
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Label {
        Text(note.title)
          .font(.subheadline.weight(.semibold))
      } icon: {
        Image(systemName: note.systemImage)
          .foregroundStyle(tint)
          .accessibilityHidden(true)
      }
      Text(note.detail)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.leading, 28)
      Button(note.action, action: onAction)
        .openCodeAccentLabel()
        .buttonStyle(.glassProminent)
        .padding(.leading, 28)
        .padding(.top, 10)
        .accessibilityIdentifier("drawer-server-note-action")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 22, style: .continuous))
    .padding(.horizontal, style.rowEdge)
    .padding(.top, 4)
    .padding(.bottom, 8)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("drawer-server-note")
  }
}
