import SwiftUI

/// Behind Home and the folder.
struct BarBackdrop: View {
  var body: some View {
    MagicBoardView()
      .ignoresSafeArea()
  }
}

/// One of our drawings, in the colour of the words beside it.
struct BarSign: View {
  let name: String
  var size: CGFloat = 24

  var body: some View {
    Image(name)
      .resizable()
      .renderingMode(.template)
      .scaledToFit()
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

/// Chat, Rho, Code, the person's own two, and Everything.
struct AppBar: View {
  let tab: StartFeature.Tab
  let isFolderOpen: Bool
  let pins: [FolderCard]
  let send: (StartFeature.Action) -> Void

  var body: some View {
    HStack(spacing: 0) {
      place("Chat", isHere: !isFolderOpen && tab == .chat, action: .tabPicked(.chat)) { BarSign(name: "p-rooms") }
      place("Rho", isHere: !isFolderOpen && tab == .rho, action: .tabPicked(.rho)) { BarSign(name: "s-openrho") }
      place("Code", isHere: !isFolderOpen && tab == .code, action: .tabPicked(.code)) { BarSign(name: "p-window") }
      ForEach(pins) { card in
        place(card.name, isHere: false, action: .cardOpened(card.id)) { BarSign(name: card.sign) }
      }
      place("Everything", isHere: isFolderOpen, action: .folderTapped(!isFolderOpen)) {
        if isFolderOpen {
          Image(systemName: "chevron.down").font(.system(size: 18, weight: .semibold)).frame(width: 24, height: 24)
        } else {
          BarSign(name: "p-folder")
        }
      }
    }
    .padding(4)
    .background(ThemePalette.canvas, in: .capsule)
    .overlay(Capsule().strokeBorder(ThemePalette.border, lineWidth: 0.5))
    .frame(maxWidth: 560)
    .padding(.horizontal, 16)
    .padding(.bottom, 4)
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isTabBar)
  }

  private func place<Icon: View>(_ name: String, isHere: Bool, action: StartFeature.Action, @ViewBuilder icon: () -> Icon) -> some View {
    Button { send(action) } label: {
      VStack(spacing: 2) {
        icon()
        Text(name)
          .font(.caption2.weight(isHere ? .semibold : .regular))
          .lineLimit(1)
          .minimumScaleFactor(0.7)
      }
      .dynamicTypeSize(...DynamicTypeSize.accessibility1)
      .frame(maxWidth: .infinity, minHeight: 50)
      // Only the place you are in is black (a lifted dark after dark); the others stand bare.
      .foregroundStyle(isHere ? ThemePalette.sendButtonForeground : ThemePalette.secondaryText)
      .background(isHere ? ThemePalette.chosenBackground : .clear, in: .capsule)
      .overlay { Capsule().strokeBorder(isHere ? ThemePalette.buttonEdge : .clear, lineWidth: 1) }
      .contentShape(.capsule)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isHere ? .isSelected : [])
    .accessibilityShowsLargeContentViewer()
  }
}

/// The message box of a page: a tap opens a new chat ready to be typed.
struct BarAskBox: View {
  let prompt: String
  var onTalk: (() -> Void)?
  let onAsk: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      Button(action: onAsk) {
        Text(prompt)
          .foregroundStyle(ThemePalette.secondaryText)
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      if let onTalk {
        Button(action: onTalk) {
          Image(systemName: "waveform")
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 40, height: 40)
            .modifier(RhoFill(shape: Circle()))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Talk with Rho")
      }
    }
    .padding(.leading, 18)
    .padding(.trailing, 8)
    .padding(.vertical, 6)
    .background(ThemePalette.canvas, in: .rect(cornerRadius: 26))
    .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(ThemePalette.border, lineWidth: 0.5))
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
  }
}

/// One chat: its name, what it does, and when.
struct BarRowView: View {
  let row: BarRow
  let onOpen: () -> Void

  var body: some View {
    Button(action: onOpen) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(row.title)
            .font(.body.weight(.semibold))
            .foregroundStyle(ThemePalette.strongText)
            .lineLimit(1)
          if !detail.isEmpty {
            Text(detail)
              .font(.footnote)
              .foregroundStyle(ThemePalette.secondaryText)
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        switch row.kind {
        case .needsYou: Circle().fill(ThemePalette.waiting).frame(width: 9, height: 9)
        case .new: Circle().fill(ThemePalette.note).frame(width: 9, height: 9)
        case .working: ProgressView().controlSize(.small)
        case .quiet: EmptyView()
        }
        Text(row.time)
          .font(.footnote)
          .foregroundStyle(ThemePalette.secondaryText)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .background(ThemePalette.canvas, in: .rect(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(ThemePalette.border, lineWidth: 0.5))
      .contentShape(.rect(cornerRadius: 16))
    }
    .buttonStyle(.plain)
    .accessibilityValue(row.kind == .needsYou ? "Needs you" : row.kind == .working ? "Working" : row.kind == .new ? "New" : "")
  }

  private var detail: String {
    [row.words, row.project].compactMap(\.self).joined(separator: " · ")
  }
}
