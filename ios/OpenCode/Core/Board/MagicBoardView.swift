import Sharing
import SwiftUI
import UIKit

/// The Magic Board behind Home and the folder: a sky whose colours drift, and dots that ripple.
/// Reads the person's settings itself, fills its frame, takes no touches and says nothing to VoiceOver.
struct MagicBoardView: View {
  @Shared(.boardWorld) private var worldID = "rings"
  @Shared(.boardDots) private var dots = .small
  @Shared(.boardPace) private var pace = .slow
  @Shared(.boardPicture) private var pictureName = ""
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  @State private var start = Date()
  @State private var picture: UIImage?

  init() {}

  var body: some View {
    let still = reduceMotion || pace == .still
    ZStack {
      if let picture {
        Color.clear
          .overlay { Image(uiImage: picture).resizable().scaledToFill() }
          .clipped()
        (colorScheme == .dark ? Color.black : Color.white).opacity(0.38)
      }
      if let world = BoardWorld.named(worldID) {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still || scenePhase == .background)) { context in
          board(colorScheme == .dark ? world.night : world.day, time: still ? 9 : 9 + context.date.timeIntervalSince(start) * pace.speed)
        }
      }
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .task(id: pictureName) {
      picture = pictureName.isEmpty ? nil : UIImage(contentsOfFile: BoardPicture.file.path)
    }
  }

  private func board(_ part: BoardWorld.Part, time: Double) -> some View {
    let onPicture = picture != nil
    // Over a picture the dots are quiet greys or whites, and the sky is the picture.
    let inks = onPicture ? (colorScheme == .dark ? ["#6f737c"] : ["#c9cbd1", "#ffffff"]) : part.dots
    let big = dots == .big
    let strength = onPicture || (big && part.strength == 0) ? 1 : part.strength
    let size = big ? 1.2 : max(part.size, 0.2)
    let shape: Double = part.shape == "rings" ? 0 : part.shape == "round" ? 1 : 2
    let falls = onPicture ? nil : part.falls
    let bursts = onPicture ? nil : part.bursts
    func three(_ list: [String]) -> [Color] {
      (0..<3).map { list.isEmpty ? .white : Color(boardHex: list[min($0, list.count - 1)]) }
    }
    let skyColors = part.sky.map { Color(boardHex: $0) }
    let inkColors = three(inks), fallColors = three(falls?.colors ?? []), fireColors = three(bursts?.colors ?? [])
    let veils = CGPoint(x: part.veils.first ?? 0.7, y: part.veils.last ?? 0.8)
    return Rectangle()
      .fill(.black)
      .visualEffect { content, proxy in
        content.colorEffect(ShaderLibrary.magicBoard(
          .float2(proxy.size),
          .float(time),
          .colorArray(skyColors),
          .float2(veils),
          .colorArray(inkColors),
          .float4(strength, size, shape, onPicture ? 1 : 0),
          .colorArray(fallColors),
          .float4(falls == nil ? 0 : 1, 1 - (falls?.amount ?? 0.58), falls?.speed ?? 1, pow(falls?.size ?? 1, 2)),
          .float(16 * (falls?.sway ?? 1)),
          .colorArray(fireColors),
          .float2(bursts == nil ? 0 : 1, bursts?.size ?? 1)
        ))
      }
  }
}
