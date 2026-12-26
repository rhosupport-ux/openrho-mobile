import ComposableArchitecture
import SwiftUI

/// Everything we make, in the folder over the board.
struct BarFolderView: View {
  let start: StoreOf<StartFeature>
  let server: OpenCodeServer
  let onlyChats: Bool
  @State private var part = FolderCard.Part.make
  @State private var query = ""
  @State private var picked: FolderCard?
  @State private var showsPlugins = false
  @Shared(.terminalsDoor) private var door

  var body: some View {
    let cards = FolderCard.shown(part: part, query: query, onlyChats: onlyChats)
    VStack(spacing: 12) {
      Text("Everything we make")
        .font(.title.weight(.bold))
        .foregroundStyle(ThemePalette.strongText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
      HStack(spacing: 4) {
        ForEach(FolderCard.Part.allCases, id: \.self) { each in
          Button { part = each; query = "" } label: {
            Text(each.title)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(part == each ? ThemePalette.sendButtonForeground : ThemePalette.strongText)
              .frame(maxWidth: .infinity, minHeight: 36)
              .background { if part == each { Capsule().fill(ThemePalette.sendButtonBackground) } }
              .contentShape(.capsule)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(part == each ? .isSelected : [])
        }
      }
      .padding(3)
      .background(ThemePalette.canvas, in: .capsule)
      .overlay(Capsule().strokeBorder(ThemePalette.border, lineWidth: 0.5))
      ScrollView {
        if cards.isEmpty {
          Text("Not in the folder. Try another word.")
            .foregroundStyle(ThemePalette.secondaryText)
            .padding(.top, 40)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .top)], spacing: 10) {
          ForEach(cards) { card in cell(card) }
        }
      }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(ThemePalette.secondaryText).accessibilityHidden(true)
        TextField("Search", text: $query)
          .submitLabel(.search)
          .autocorrectionDisabled()
      }
      .padding(.horizontal, 16)
      .frame(minHeight: 48)
      .background(ThemePalette.canvas, in: .capsule)
      .overlay(Capsule().strokeBorder(ThemePalette.border, lineWidth: 0.5))
      .padding(.bottom, 8)
    }
    .padding(.horizontal, 16)
    .padding(.top, 8)
    .frame(maxWidth: 700)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background { BarBackdrop() }
    .screenName("Everything")
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape) { start.send(.folderTapped(false)) }
    .sheet(item: $picked) { card in
      pick(card)
        .presentationDetents([.medium, .large])
    }
    .sheet(isPresented: $showsPlugins) {
      NavigationStack {
        List {
          NavigationLink("Skills") { SkillsView(server: server) }
          NavigationLink("Connectors") { ConnectorsView(server: server) }
        }
        .navigationTitle("Plugins")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close") { showsPlugins = false }
          }
        }
      }
    }
  }

  private func cell(_ card: FolderCard) -> some View {
    Button { picked = card } label: {
      VStack(alignment: .leading, spacing: 0) {
        picture(card).frame(height: 92)
        VStack(alignment: .leading, spacing: 2) {
          Text(card.name)
            .font(.body.weight(.semibold))
            .foregroundStyle(ThemePalette.strongText)
          Text(card.does)
            .font(.footnote)
            .foregroundStyle(ThemePalette.secondaryText)
            .lineLimit(3)
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .background(ThemePalette.canvas)
      .clipShape(.rect(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(ThemePalette.border, lineWidth: 0.5))
      .contentShape(.rect(cornerRadius: 18))
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private func picture(_ card: FolderCard) -> some View {
    if let file = card.picture {
      StartPicture(file: file, fills: true)
    } else {
      BarSign(name: card.sign, size: 44)
        .foregroundStyle(ThemePalette.strongText)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func pick(_ card: FolderCard) -> some View {
    let isPinned = start.pins.contains(card.id)
    return ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        picture(card).frame(height: 160).clipShape(.rect(cornerRadius: 16))
        Text(card.name).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
        Text(card.does).foregroundStyle(ThemePalette.secondaryText)
        Button { open(card) } label: {
          Text("Open")
            .font(.body.weight(.semibold))
            .foregroundStyle(ThemePalette.sendButtonForeground)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(ThemePalette.sendButtonBackground, in: .capsule)
        }
        .buttonStyle(.plain)
        Button { start.send(.pinTapped(card.id)) } label: {
          Text(isPinned ? "Take out of the bar" : "Put in the bar")
            .font(.body.weight(.semibold))
            .foregroundStyle(ThemePalette.strongText)
            .frame(maxWidth: .infinity, minHeight: 48)
            .overlay(Capsule().strokeBorder(ThemePalette.border, lineWidth: 1))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
      }
      .padding(20)
    }
  }

  private func open(_ card: FolderCard) {
    picked = nil
    if card.id == "plugins" { return showsPlugins = true }
    BarDoors.open(card.id, start: start, door: $door)
  }
}

/// Where a card leads, from the folder and from the bar.
@MainActor
enum BarDoors {
  static func open(_ id: String, start: StoreOf<StartFeature>, door: Shared<TerminalsDoor?>) {
    switch id {
    case "terminals":
      start.send(.folderTapped(false))
      door.withLock { $0 = TerminalsDoor() }
    case "servers":
      start.send(.folderTapped(false))
      start.send(.asked(.computers))
    case "voice":
      start.send(.folderTapped(false))
      start.send(.asked(.voicePage))
    case "plugins":
      start.send(.folderTapped(true))
    default:
      start.send(.cardOpened(id))
    }
  }
}
