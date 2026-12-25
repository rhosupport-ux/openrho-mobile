import SwiftUI

/// One of the start's own pictures.
struct StartPicture: View {
  let file: String?
  var description: String?
  var fills = false
  @State private var picture: UIImage?

  var body: some View {
    Color.clear
      .overlay {
        if let picture {
          Image(uiImage: picture)
            .resizable()
            .aspectRatio(contentMode: fills ? .fill : .fit)
        }
      }
      .clipped()
      .accessibilityElement()
      .accessibilityLabel(description ?? "")
      .accessibilityAddTraits(.isImage)
      .accessibilityHidden(description == nil)
      .task(id: file) {
        guard let file else { return picture = nil }
        picture = await StartCatalog.picture(file)
      }
  }
}

struct StartTitle: View {
  let text: String
  @ScaledMetric private var size: CGFloat

  /// 30 as drawn; a page with a picture above it 27.
  init(_ text: String, size: CGFloat = 30) {
    self.text = text
    _size = ScaledMetric(wrappedValue: size, relativeTo: .title)
  }

  var body: some View {
    Text(text)
      .font(.system(size: size, weight: .semibold))
      .tracking(-0.02 * size)
      .foregroundStyle(ThemePalette.strongText)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity)
      .accessibilityAddTraits(.isHeader)
  }
}

struct StartLead: View {
  let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(.body)
      .foregroundStyle(ThemePalette.secondaryText)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity)
  }
}

struct StartNote: View {
  let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(.subheadline)
      .foregroundStyle(ThemePalette.secondaryText)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity)
  }
}

struct StartHeading: View {
  let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(ThemePalette.secondaryText)
      .padding(.leading, 4)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityAddTraits(.isHeader)
  }
}

/// The page's one thing to press, or the quieter one under it, at full width.
struct StartButton: View {
  let title: String
  var isPrimary = true
  let action: () -> Void

  init(_ title: String, isPrimary: Bool = true, action: @escaping () -> Void) {
    self.title = title
    self.isPrimary = isPrimary
    self.action = action
  }

  var body: some View {
    if isPrimary {
      Button(action: action) { label }
        .openCodePrimaryButton()
        .tint(ThemePalette.accent)
    } else {
      Button(action: action) {
        label
          .foregroundStyle(ThemePalette.text)
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
          .frame(minHeight: 50)
          .background(ThemePalette.houseCard, in: .capsule)
          .openCodeTapTarget()
      }
      .openCodePressStyle()
    }
  }

  private var label: some View {
    Text(title)
      .font(.headline)
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity)
  }
}

/// Words only: Skip, Later, Show me another.
struct StartPlain: View {
  let title: String
  var leads = false
  let action: () -> Void

  init(_ title: String, leads: Bool = false, action: @escaping () -> Void) {
    self.title = title
    self.leads = leads
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Text(title)
          .font(.callout.weight(.semibold))
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
          .layoutPriority(1)
        if leads {
          Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .accessibilityHidden(true)
        }
      }
      .foregroundStyle(ThemePalette.accent)
      .padding(.horizontal, 14)
      .openCodeTapTarget()
    }
    .openCodePressStyle()
  }
}

/// A solid card that is pressed or chosen as one piece. `isChosen` nil: a card that only opens something.
struct StartCard<Content: View>: View {
  var isChosen: Bool?
  var padding: CGFloat = 14
  let action: () -> Void
  @ViewBuilder let content: Content

  var body: some View {
    Button(action: action) {
      content
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .startCard(isChosen: isChosen == true)
        .openCodeTapTarget()
    }
    .openCodePressStyle()
    .accessibilityAddTraits(isChosen == true ? .isSelected : [])
  }
}

extension View {
  /// The house card: solid, no shadow, no border.
  func startCard(isChosen: Bool = false) -> some View {
    background {
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .fill(isChosen ? AnyShapeStyle(ThemePalette.accent.opacity(0.18)) : AnyShapeStyle(ThemePalette.houseCard))
    }
    .clipShape(.rect(cornerRadius: 20, style: .continuous))
  }
}

/// Picture, name and what it means, in one row.
struct StartRow<Icon: View>: View {
  let title: String
  let note: String?
  var isChosen: Bool?
  let action: () -> Void
  @ViewBuilder let icon: Icon

  private var symbol: String? {
    switch isChosen {
    case nil: "chevron.right"
    case true?: "checkmark"
    case false?: nil
    }
  }

  var body: some View {
    StartCard(isChosen: isChosen, action: action) {
      HStack(spacing: 12) {
        icon
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(.headline)
            .foregroundStyle(ThemePalette.text)
          if let note {
            Text(note)
              .font(.subheadline)
              .foregroundStyle(ThemePalette.secondaryText)
          }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        if let symbol {
          Image(systemName: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(ThemePalette.secondaryText)
            .accessibilityHidden(true)
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

/// A tile with the first letter, for what has no picture of ours.
struct StartLetter: View {
  let letter: String
  let size: CGFloat
  var ground = ThemePalette.canvas

  var body: some View {
    Text(letter)
      .font(.headline)
      .foregroundStyle(ThemePalette.accent)
      .frame(width: size, height: size)
      .background(ground, in: .rect(cornerRadius: size / 4, style: .continuous))
      .accessibilityHidden(true)
  }
}

/// Two to a row; one to a row at the large text sizes.
struct StartPairs<Item: Identifiable, Cell: View>: View {
  let items: [Item]
  @ViewBuilder let cell: (Item) -> Cell
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let across = dynamicTypeSize.isAccessibilitySize ? 1 : 2
    Grid(horizontalSpacing: 8, verticalSpacing: 8) {
      ForEach(Array(stride(from: 0, to: items.count, by: across)), id: \.self) { start in
        let row = items[start..<min(start + across, items.count)]
        GridRow {
          ForEach(row) { item in
            // The last one alone stands at full width.
            cell(item).gridCellColumns(row.count == 1 ? across : 1)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

/// What a voice said: play, its loudness as bars, the seconds left. The app's own clip player plays it.
struct StartVoice: View {
  let sample: StartCatalog.Sample
  @State private var player = MadeOnce<InlineAudioPlayerController>()

  /// A clip that lies in the app needs no server.
  private static let here = OpenCodeServer(url: "", username: "", password: "")
  private static let backend = InlineAudioPlayerBackend(
    resolve: { file, _, _, _, _ in .file(URL(filePath: file.path)) },
    makePlayer: InlineAudioPlayerBackend.live.makePlayer
  )

  var body: some View {
    let player = player.make { InlineAudioPlayerController(backend: Self.backend) }
    let file = AgentFileReference(path: sample.files.first.flatMap(StartCatalog.url)?.path(percentEncoded: false) ?? "")
    let clip = player.snapshot(for: .init(file: file, server: Self.here, directory: nil), durationFallback: sample.seconds)
    let isPlaying = clip.phase == .playing || clip.phase == .loading
    let played = clip.duration.map { $0 > 0 ? min(1, clip.elapsed / $0) : 0 } ?? 0
    HStack(spacing: 12) {
      Button {
        player.togglePlayPause(file: file, server: Self.here, directory: nil)
      } label: {
        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
          .font(.title3)
          .foregroundStyle(ThemePalette.canvas)
          .frame(width: 48, height: 48)
          .background(ThemePalette.accent, in: .circle)
          .openCodeTapTarget()
      }
      .openCodePressStyle()
      .accessibilityLabel(isPlaying ? "Pause" : "Play")
      bars(played: played)
      Text(verbatim: "0:" + String(format: "%02d", Int(((sample.seconds ?? 0) * (1 - played)).rounded(.up))))
        .font(.footnote.monospacedDigit())
        .foregroundStyle(ThemePalette.secondaryText)
    }
    .onDisappear { player.pause() }
  }

  private func bars(played: Double) -> some View {
    let loud = sample.loud ?? []
    return HStack(spacing: 2) {
      ForEach(Array(loud.enumerated()), id: \.offset) { index, level in
        Capsule()
          .fill(played > 0 && Double(index) <= played * Double(loud.count) ? ThemePalette.accent : ThemePalette.tertiaryText.opacity(0.45))
          .frame(maxWidth: 4)
          .frame(height: 36 * CGFloat(max(level, 8)) / 100)
      }
    }
    .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36)
    .accessibilityHidden(true)
  }
}

/// What was asked, the answer and where it was found.
struct StartAnswerCard: View {
  let sample: StartCatalog.Sample
  var showsAsk = true

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if showsAsk {
        Text(sample.ask)
          .font(.footnote)
          .foregroundStyle(ThemePalette.secondaryText)
      }
      Text(sample.results?.first?.says ?? "")
        .font(.body)
        .foregroundStyle(ThemePalette.text)
      Text((sample.results ?? []).map(\.site).joined(separator: "   "))
        .font(.footnote)
        .foregroundStyle(ThemePalette.accent)
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .startCard()
  }
}
