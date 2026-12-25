import SwiftUI

/// Where a new chat will run, the message box's first line: folder, name, and
/// the computer when more than one is saved, over the real path. A press
/// picks another; the path's own press shows it whole, with Copy.
struct PlaceChip: View {
  var place: ChatPlace
  var onPick: () -> Void
  var onCopy: (String) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button(action: onPick) {
        HStack(spacing: 6) {
          Image(systemName: place.isGone ? "exclamationmark.triangle" : "folder.fill")
            .font(.footnote)
          Text(place.title)
            .font(.subheadline.weight(.semibold))
            // The warning is a sentence; a name keeps both its ends, the computer's too.
            .lineLimit(place.isGone ? 3 : 1)
            .truncationMode(.middle)
            .multilineTextAlignment(.leading)
          Image(systemName: "chevron.down")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .foregroundStyle(place.isGone ? ThemePalette.stopped : ThemePalette.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(place.isGone ? ThemePalette.stopped.opacity(0.12) : Color.primary.opacity(0.07), in: .capsule)
        // The pill is smaller than its target; two lines in large letters still keep off the path.
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(place.title)
      .accessibilityHint("Chooses where the chat starts")
      .accessibilityIdentifier("place-chip")
      if let directory = place.directory {
        PlacePath(path: directory, onCopy: onCopy)
          .padding(.horizontal, 12)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A real path: shortened in the middle, whole with Copy after a press; a
/// hold copies at once.
struct PlacePath: View {
  var path: String
  var onCopy: (String) -> Void
  /// The path shown whole, so another folder starts short again.
  @State private var whole: String?

  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      Text(path)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .lineLimit(whole == path ? nil : 1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 6)
        .contentShape(.rect)
        .onTapGesture { whole = whole == path ? nil : path }
        .onLongPressGesture { onCopy(path) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the whole path")
        .accessibilityAction(named: "Copy path") { onCopy(path) }
        .accessibilityIdentifier("place-path")
      if whole == path {
        Button("Copy path") { onCopy(path) }
          .font(.footnote.weight(.semibold))
          .frame(minHeight: 44)
          .accessibilityIdentifier("place-copy")
      }
    }
  }
}
