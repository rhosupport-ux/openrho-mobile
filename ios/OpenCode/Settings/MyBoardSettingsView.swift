import PhotosUI
import Sharing
import SwiftUI

/// My board: the real board stands behind, so every choice is seen as it is made.
struct MyBoardSettingsView: View {
  @Shared(.boardWorld) private var worldID = "rings"
  @Shared(.boardDots) private var dots = .small
  @Shared(.boardPace) private var pace = .slow
  @Shared(.boardPicture) private var pictureName = ""
  @Environment(\.colorScheme) private var colorScheme
  @State private var picked: PhotosPickerItem?
  @State private var pickFailed = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        heading("Colours")
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 14) {
            ForEach(BoardWorld.all) { world in worldButton(world) }
          }
          .padding(.vertical, 2)
        }
        heading("Dots")
        RhoChoice(values: BoardDots.allCases, chosen: Binding($dots), title: \.title)
        heading("Moving")
        RhoChoice(values: BoardPace.allCases, chosen: Binding($pace), title: \.title)
        heading("Behind")
        HStack(spacing: 12) {
          Button {
            $pictureName.withLock { $0 = "" }
          } label: {
            Label("Sky", systemImage: "cloud").frame(maxWidth: .infinity)
          }
          .buttonStyle(RhoChoiceStyle(isChosen: pictureName.isEmpty))
          .accessibilityAddTraits(pictureName.isEmpty ? [.isSelected] : [])
          PhotosPicker(selection: $picked, matching: .images) {
            Label("Your photo", systemImage: "photo").frame(maxWidth: .infinity)
          }
          .buttonStyle(RhoChoiceStyle(isChosen: !pictureName.isEmpty))
          .accessibilityAddTraits(pictureName.isEmpty ? [] : [.isSelected])
        }
        .frame(minHeight: 44)
        if pickFailed {
          Text("That picture could not be opened.").font(.footnote).foregroundStyle(ThemePalette.stopped)
        }
      }
      .padding(18)
      .openCodeGlass(in: .rect(cornerRadius: 26))
      .padding(.horizontal, 16)
      .padding(.top, 220)
      .padding(.bottom, 24)
    }
    .background { MagicBoardView() }
    .navigationTitle("My board")
    .navigationBarTitleDisplayMode(.inline)
    .screenName("Settings › Appearance › My board")
    .onChange(of: picked) { _, item in
      guard let item else { return }
      Task {
        let data = try? await item.loadTransferable(type: Data.self)
        let saved = data.map(BoardPicture.save) ?? false
        pickFailed = !saved
        if saved { $pictureName.withLock { $0 = UUID().uuidString } }
        picked = nil
      }
    }
  }

  private func heading(_ text: String) -> some View {
    Text(text).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
  }

  private func worldButton(_ world: BoardWorld) -> some View {
    let part = colorScheme == .dark ? world.night : world.day
    let chosen = world.id == worldID
    return Button {
      $worldID.withLock { $0 = world.id }
    } label: {
      VStack(spacing: 5) {
        Circle()
          .fill(LinearGradient(
            colors: [Color(boardHex: part.sky[1]), Color(boardHex: part.dots.last ?? "#ffffff")],
            startPoint: .topLeading, endPoint: .bottomTrailing
          ))
          .frame(width: 46, height: 46)
          .overlay { Circle().strokeBorder(Color.primary, lineWidth: chosen ? 2.5 : 0).padding(-4) }
          .padding(4)
        Text(world.name).font(.caption2).lineLimit(1)
      }
      .frame(minWidth: 60)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(world.name)
    .accessibilityAddTraits(chosen ? [.isSelected] : [])
  }
}
