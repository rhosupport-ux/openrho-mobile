// OpenRho origin: new file. Pairing as LOCKED 13 has it: the same picture in dots on both screens, then the claw.
import ComposableArchitecture
import SwiftUI
import UIKit

/// One of the pictures the computer and the phone both draw, `side` dots square.
nonisolated struct PairingPicture: Equatable, Sendable, Decodable {
  static let side = 46
  var id: String
  /// Three characters a dot, row by row: a hex colour, or `...` for none.
  var dots: String

  private struct File: Decodable { var pictures: [PairingPicture] }

  static let all: [PairingPicture] = {
    guard let url = Bundle.main.url(forResource: "pictures", withExtension: "json"),
          let data = try? Data(contentsOf: url)
    else { return [] }
    return (try? JSONDecoder().decode(File.self, from: data))?.pictures ?? []
  }()

  static func named(_ id: String) -> PairingPicture? { all.first { $0.id == id } }

  /// Where each dot sits (0 … 1) and its colour.
  var points: [(x: Double, y: Double, rgb: Int)] {
    let characters = Array(dots)
    return (0 ..< characters.count / 3).compactMap { index in
      guard let rgb = Int(String(characters[index * 3 ..< index * 3 + 3]), radix: 16) else { return nil }
      return ((Double(index % Self.side) + 0.5) / Double(Self.side), (Double(index / Self.side) + 0.5) / Double(Self.side), rgb)
    }
  }
}

/// Tells the computer its code was read, so it turns into the picture. It redeems nothing,
/// and an older computer or a lost request changes nothing here.
nonisolated enum PairingSeenKey: DependencyKey {
  static let liveValue: @Sendable (OpenCodePairingLink) async -> Void = { link in
    await withTaskGroup(of: Void.self) { group in
      for origin in link.redeemOrigins {
        guard let base = URL(string: origin) else { continue }
        group.addTask {
          var request = URLRequest(url: base.appending(path: "auth/connect/\(link.code)/seen"), timeoutInterval: 8)
          request.httpMethod = "POST"
          _ = try? await URLSession.shared.data(for: request)
        }
      }
    }
  }
  static let testValue: @Sendable (OpenCodePairingLink) async -> Void = { _ in }
}

extension DependencyValues {
  var pairingSeen: @Sendable (OpenCodePairingLink) async -> Void {
    get { self[PairingSeenKey.self] }
    set { self[PairingSeenKey.self] = newValue }
  }
}

/// "Same picture on both?": the dots gather into it, and after a yes they become the claw.
struct PairingPictureView: View {
  let picture: PairingPicture
  let answered: (Bool) -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var gathered = 0.0
  @State private var clawed = 0.0

  private var name: String { picture.id.prefix(1).uppercased() + picture.id.dropFirst() }

  var body: some View {
    VStack(spacing: 18) {
      Spacer()
      Text("Same picture on both?")
        .font(.title.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
      PairingDots(picture: picture.points, claw: PairingDots.claw, gathered: gathered, clawed: clawed)
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 320)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isImage)
      Text(name).font(.title3.weight(.semibold))
      Text("Your computer shows a picture now. If it is this one, it is your computer.")
        .font(.callout)
        .foregroundStyle(ThemePalette.secondaryText)
        .multilineTextAlignment(.center)
      Spacer()
      Button { accept() } label: {
        Text("Yes, same picture").font(.headline).frame(maxWidth: .infinity, minHeight: 52)
      }
      .buttonStyle(HouseButtonStyle(shape: Capsule()))
      Button { answered(false) } label: {
        Text("No, stop").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
      }
      .buttonStyle(HouseButtonStyle(shape: Capsule()))
    }
    .disabled(clawed > 0)
    .padding(24)
    .frame(maxWidth: 480)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ThemePalette.canvas.ignoresSafeArea())
    .accessibilityAddTraits(.isModal)
    .onAppear {
      withAnimation(reduceMotion ? nil : .smooth(duration: 1.6)) { gathered = 1 }
    }
  }

  private func accept() {
    guard !reduceMotion else { return answered(true) }
    withAnimation(.smooth(duration: 1.1)) { clawed = 1 } completion: { answered(true) }
  }
}

private struct PairingDots: View, Animatable {
  let picture: [(x: Double, y: Double, rgb: Int)]
  let claw: [CGPoint]
  var gathered: Double
  var clawed: Double

  var animatableData: AnimatablePair<Double, Double> {
    get { AnimatablePair(gathered, clawed) }
    set { gathered = newValue.first; clawed = newValue.second }
  }

  /// The claw as places for dots, read off its sign.
  static let claw: [CGPoint] = {
    let side = PairingPicture.side
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    guard let image = UIImage(named: "s-openrho") else { return [] }
    pixels.withUnsafeMutableBytes { buffer in
      guard let context = CGContext(
        data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else { return }
      UIGraphicsPushContext(context)
      context.translateBy(x: 0, y: CGFloat(side))
      context.scaleBy(x: 1, y: -1)
      image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
      UIGraphicsPopContext()
    }
    return (0 ..< side * side).filter { pixels[$0 * 4 + 3] > 90 }.map {
      CGPoint(x: (Double($0 % side) + 0.5) / Double(side), y: (Double($0 / side) + 0.5) / Double(side))
    }
  }()

  var body: some View {
    Canvas { context, size in
      let dot = size.width / Double(PairingPicture.side) * 0.96
      for (index, point) in picture.enumerated() {
        // Every dot starts out on a ring round the middle.
        let angle = Double(index) * 2.39996
        let radius = 0.55 + Double(index % 37) / 100
        var x = 0.5 + cos(angle) * radius * (1 - gathered) + (point.x - 0.5) * gathered
        var y = 0.5 + sin(angle) * radius * (1 - gathered) + (point.y - 0.5) * gathered
        var colour = Color(
          red: Double(point.rgb >> 8 & 15) / 15, green: Double(point.rgb >> 4 & 15) / 15, blue: Double(point.rgb & 15) / 15
        )
        if clawed > 0, !claw.isEmpty {
          let place = claw[index % claw.count]
          x += (place.x - x) * clawed
          y += (place.y - y) * clawed
          if clawed > 0.5 { colour = ThemePalette.strongText }
        }
        context.fill(
          Path(ellipseIn: CGRect(x: x * size.width - dot / 2, y: y * size.height - dot / 2, width: dot, height: dot)),
          with: .color(colour.opacity(0.35 + 0.65 * gathered))
        )
      }
    }
  }
}
