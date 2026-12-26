import CoreGraphics
import Foundation

/// The hand-drawn state symbols as data: strokes of ink in drawing order, and
/// their movements in numbers. One file for the web, the iPhone and Android.
nonisolated struct StateSymbolDrawings: Decodable, Sendable {
  struct Stroke: Decodable, Sendable {
    /// The pen's line, along which the ink appears.
    var d: String
    /// The finished ink, a filled outline.
    var ink: String
    var ms: Double
  }

  struct Move: Decodable, Sendable {
    var strokes: [Int]
    var kind: String
    var x: Double?
    var y: Double?
    var turn: Double?
    var about: [Double]?
    var ms: Double
    var after: Double?
    var times: Double?
  }

  struct Drawing: Decodable, Sendable {
    var strokes: [Stroke]
    /// Its own small movement, once it is drawn.
    var hover: [Move]
    /// For as long as it stands.
    var always: [Move]?
  }

  /// Three cuts, like a typeface.
  enum Cut: String, Sendable {
    case small, middle, big
  }

  /// One place in a movement: when, then the share of x, y and turn, and the opacity.
  struct Pose: Equatable, Sendable {
    var time, x, y, turn, opacity: Double
  }

  struct Draw: Decodable, Sendable { var gap: Double }
  struct Press: Decodable, Sendable { var scale: Double; var ms: Double }

  var box: Double
  /// How wide the pen's line uncovers the ink, in the box's units.
  var reveal: [String: Double]
  var sizes: [String: Double]
  /// The house colour a symbol brings of its own; the others take the words'.
  var colour: [String: String]
  var draw: Draw
  var press: Press
  var poses: [String: [Pose]]
  var symbols: [String: [String: Drawing]]

  private enum CodingKeys: String, CodingKey { case box, reveal, sizes, colour, draw, press, kinds, symbols }

  /// `redraw` stands in the same table as a sentence.
  private struct Kind: Decodable {
    var poses: [Pose]?
    init(from decoder: any Decoder) throws {
      let rows = try? decoder.singleValueContainer().decode([[Double]].self)
      poses = rows?.filter { $0.count == 5 }.map { Pose(time: $0[0], x: $0[1], y: $0[2], turn: $0[3], opacity: $0[4]) }
    }
  }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    box = try values.decode(Double.self, forKey: .box)
    reveal = try values.decode([String: Double].self, forKey: .reveal)
    sizes = try values.decode([String: Double].self, forKey: .sizes)
    colour = try values.decode([String: String].self, forKey: .colour)
    draw = try values.decode(Draw.self, forKey: .draw)
    press = try values.decode(Press.self, forKey: .press)
    poses = try values.decode([String: Kind].self, forKey: .kinds).compactMapValues(\.poses)
    symbols = try values.decode([String: [String: Drawing]].self, forKey: .symbols)
  }

  static let shared = load("state-symbols")
  /// The step signs of the calm chat stream (`shared/step-signs`).
  static let steps = load("step-signs")

  private static func load(_ file: String) -> StateSymbolDrawings? {
    Bundle.main.url(forResource: file, withExtension: "json")
      .flatMap { try? Data(contentsOf: $0) }
      .flatMap { try? JSONDecoder().decode(StateSymbolDrawings.self, from: $0) }
  }

  func cut(size: Double) -> Cut {
    size >= sizes["big"] ?? 40 ? .big : size >= sizes["middle"] ?? 20 ? .middle : .small
  }

  func drawing(_ name: String, size: Double) -> Drawing? { symbols[name]?[cut(size: size).rawValue] }

  /// The lines use only M, L, C and Z, with absolute numbers.
  static func path(_ d: String) -> CGPath {
    let path = CGMutablePath()
    let scanner = Scanner(string: d)
    scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n")
    func point() -> CGPoint? {
      guard let x = scanner.scanDouble(), let y = scanner.scanDouble() else { return nil }
      return CGPoint(x: x, y: y)
    }
    var command: Character = "M"
    while !scanner.isAtEnd {
      if let next = scanner.scanCharacters(from: CharacterSet(charactersIn: "MLCZ")) {
        if next.contains("Z") { path.closeSubpath() }
        command = next.last ?? command
      }
      switch command {
      case "Z": continue
      case "M":
        guard let to = point() else { return path }
        path.move(to: to)
        command = "L"
      case "L":
        guard let to = point() else { return path }
        path.addLine(to: to)
      default:
        guard let one = point(), let two = point(), let to = point() else { return path }
        path.addCurve(to: to, control1: one, control2: two)
      }
    }
    return path
  }
}
