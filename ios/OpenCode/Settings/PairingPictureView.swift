// OpenRho origin: new file. Pairing as LOCKED 13 has it: the same picture in dots on both screens, then the claw.
import ComposableArchitecture
import CryptoKit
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

/// What pairing tells a computer about the picture. It redeems and proves nothing, and an
/// older computer or a lost request changes nothing here.
nonisolated enum PairingSendKey: DependencyKey {
  static let liveValue: @Sendable (URLRequest) async -> Void = { request in
    _ = try? await URLSession.shared.data(for: request)
  }
  static let testValue: @Sendable (URLRequest) async -> Void = { _ in }
}

nonisolated extension DependencyValues {
  var pairingSend: @Sendable (URLRequest) async -> Void {
    get { self[PairingSendKey.self] }
    set { self[PairingSendKey.self] = newValue }
  }
}

nonisolated extension OpenCodePairingLink {
  /// "Your code was read", to every address: the computer turns into the picture. It does not spend the code.
  var seenRequests: [URLRequest] {
    redeemOrigins.compactMap { origin in
      guard let base = URL(string: origin) else { return nil }
      var request = URLRequest(url: base.appending(path: "auth/connect/\(code)/seen"), timeoutInterval: 8)
      request.httpMethod = "POST"
      return request
    }
  }
}

/// A computer of the account needs no yes: at the first connection both screens just play the same picture.
nonisolated enum PairingGreeting {
  /// The table and the hash are one for desktop, iPhone and Android.
  static func index(machine: String, phone: String, count: Int) -> Int {
    let first = SHA256.hash(data: Data("\(machine):\(phone)".utf8)).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    return Int(first % UInt32(count))
  }

  /// The picture and the word to the computer, once for each computer; nil after that.
  static func take(for server: OpenCodeServer, in defaults: UserDefaults) -> (picture: PairingPicture, request: URLRequest)? {
    let parts = server.relayPath.split(separator: "/")
    let all = PairingPicture.all
    guard parts.count == 4, !all.isEmpty else { return nil }
    let machine = String(parts[2])
    let greeted = defaults.stringArray(forKey: "pairing-greeted") ?? []
    guard !greeted.contains(machine) else { return nil }
    defaults.set(greeted + [machine], forKey: "pairing-greeted")
    let phone = defaults.string(forKey: "pairing-device-id") ?? UUID().uuidString
    defaults.set(phone, forKey: "pairing-device-id")
    let index = index(machine: machine, phone: phone, count: all.count)
    guard let url = server.endpoint(path: "/v1/health", query: [URLQueryItem(name: "picture", value: String(index))]) else { return nil }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
    server.authorize(&request)
    return (all[index], request)
  }
}

/// "Same picture on both?": the dots gather into it, and after a yes they become the claw.
struct PairingPictureView: View {
  let picture: PairingPicture
  /// False for a computer of the account: the scene plays through by itself.
  var asks = true
  /// Which computer it is and what pairing it replaces, in the alert's words.
  var detail = ""
  let answered: (Bool) -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var gathered = 0.0
  @State private var clawed = 0.0

  private var name: String { picture.id.prefix(1).uppercased() + picture.id.dropFirst() }

  var body: some View {
    VStack(spacing: 18) {
      Spacer()
      if asks {
        Text("Same picture on both?")
          .font(.title.weight(.semibold))
          .accessibilityAddTraits(.isHeader)
      }
      PairingDots(picture: picture.points, claw: PairingDots.claw, gathered: gathered, clawed: clawed)
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 320)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isImage)
      Text(name).font(.title3.weight(.semibold))
      if asks {
        Text("Your computer shows a picture now. If it is this one, it is your computer.")
          .font(.callout)
          .foregroundStyle(ThemePalette.secondaryText)
          .multilineTextAlignment(.center)
        Text(detail)
          .font(.footnote)
          .foregroundStyle(ThemePalette.secondaryText)
          .multilineTextAlignment(.center)
      }
      Spacer()
      if asks {
        Button { accept() } label: {
          Text("Yes, same picture").font(.headline).frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(HouseButtonStyle(shape: Capsule()))
        Button { answered(false) } label: {
          Text("No, stop").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(HouseButtonStyle(shape: Capsule()))
      }
    }
    .disabled(clawed > 0)
    .padding(24)
    .frame(maxWidth: 480)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ThemePalette.canvas.ignoresSafeArea())
    .accessibilityAddTraits(.isModal)
    .contentShape(.rect)
    .onTapGesture { if !asks { answered(true) } }
    .onAppear {
      withAnimation(reduceMotion ? nil : .smooth(duration: 1.6)) { gathered = 1 }
    }
    .task {
      guard !asks else { return }
      try? await Task.sleep(for: .seconds(2.6))
      if !Task.isCancelled { accept() }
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
