import Foundation
import Sharing
import SwiftUI
import UIKit

/// The person's own Magic Board: a colour world, dot size, how it moves, their picture behind.
/// The worlds are one file for both phones (`shared/board`).
nonisolated struct BoardWorld: Decodable, Equatable, Identifiable, Sendable {
  struct Falls: Decodable, Equatable, Sendable {
    var colors: [String]
    var amount, speed, size, sway: Double
  }

  struct Bursts: Decodable, Equatable, Sendable {
    var colors: [String]
    var size: Double
  }

  /// One side of a world: by day or after dark.
  struct Part: Decodable, Equatable, Sendable {
    var sky: [String]
    var veils: [Double]
    var dots: [String]
    var strength, size: Double
    /// "rings", "round" or "braille".
    var shape: String
    var falls: Falls?
    var bursts: Bursts?
  }

  var id: String
  var name: String
  var day: Part
  var night: Part

  private struct File: Decodable { var worlds: [BoardWorld] }

  static let all: [BoardWorld] = Bundle.main.url(forResource: "board-worlds", withExtension: "json")
    .flatMap { try? Data(contentsOf: $0) }
    .flatMap { try? JSONDecoder().decode(File.self, from: $0) }?
    .worlds ?? []

  static func named(_ id: String) -> BoardWorld? { all.first { $0.id == id } ?? all.first }
}

nonisolated enum BoardDots: String, CaseIterable, Sendable {
  case small, big
  var title: String { self == .small ? "Small" : "Big" }
}

nonisolated enum BoardPace: String, CaseIterable, Sendable {
  case fast, slow, still
  var title: String { rawValue.capitalized }
  var speed: Double {
    switch self {
    case .fast: 2.6
    case .slow: 1
    case .still: 0
    }
  }
}

extension SharedKey where Self == AppStorageKey<String>.Default {
  nonisolated static var boardWorld: Self { Self[.appStorage("board-world"), default: "rings"] }
  /// Empty is the sky; else names the saved picture, so a new one is seen as new.
  nonisolated static var boardPicture: Self { Self[.appStorage("board-picture"), default: ""] }
}

extension SharedKey where Self == AppStorageKey<BoardDots>.Default {
  nonisolated static var boardDots: Self { Self[.appStorage("board-dots"), default: .small] }
}

extension SharedKey where Self == AppStorageKey<BoardPace>.Default {
  nonisolated static var boardPace: Self { Self[.appStorage("board-pace"), default: .slow] }
}

/// The person's own picture behind the board, kept on this phone only.
nonisolated enum BoardPicture {
  static var file: URL { URL.applicationSupportDirectory.appending(path: "board-picture.jpg") }

  /// Saves it no larger than a screen needs. False when it is not a picture.
  static func save(_ data: Data) -> Bool {
    guard let image = UIImage(data: data) else { return false }
    let scale = min(1, 1800 / max(image.size.width, image.size.height, 1))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let small = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
    try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
    return (try? small.write(to: file, options: .atomic)) != nil
  }
}

extension Color {
  /// “#aabbcc”, as the board's worlds write their colours.
  nonisolated init(boardHex hex: String) {
    let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
    self.init(.sRGB, red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
  }
}
