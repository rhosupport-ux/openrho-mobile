import CoreGraphics
import Foundation

/// The hand-drawn state symbols as data: pen strokes in drawing order, and
/// their movements in numbers. One file for the web, the iPhone and Android.
nonisolated struct StateSymbolDrawings: Decodable, Sendable {
  struct Stroke: Decodable, Sendable {
    var d: String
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

  struct Symbol: Decodable, Sendable {
    var big: Drawing
    var small: Drawing?
  }

  /// One place in a movement: when, then the share of x, y and turn, and the opacity.
  struct Pose: Equatable, Sendable {
    var time, x, y, turn, opacity: Double
  }

  struct Draw: Decodable, Sendable { var gap: Double }
  struct Press: Decodable, Sendable { var scale: Double; var ms: Double }

  var box: Double
  var pen: [String: Double]
  var small: Double
  var draw: Draw
  var press: Press
  var poses: [String: [Pose]]
  var symbols: [String: Symbol]

  private enum CodingKeys: String, CodingKey { case box, pen, small, draw, press, kinds, symbols }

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
    pen = try values.decode([String: Double].self, forKey: .pen)
    small = try values.decode(Double.self, forKey: .small)
    draw = try values.decode(Draw.self, forKey: .draw)
    press = try values.decode(Press.self, forKey: .press)
    poses = try values.decode([String: Kind].self, forKey: .kinds).compactMapValues(\.poses)
    symbols = try values.decode([String: Symbol].self, forKey: .symbols)
  }

  static let shared: StateSymbolDrawings? = Bundle.main.url(forResource: "state-symbols", withExtension: "json")
    .flatMap { try? Data(contentsOf: $0) }
    .flatMap { try? JSONDecoder().decode(StateSymbolDrawings.self, from: $0) }

  func drawing(_ name: String, size: Double) -> Drawing? {
    symbols[name].map { size <= small ? $0.small ?? $0.big : $0.big }
  }

  /// In the box's own units, as the strokes are.
  func penWidth(size: Double) -> Double {
    pen[size <= small ? "16" : size < 40 ? "24" : "64"] ?? 1.7
  }

  /// The strokes use only M, L and C, with absolute numbers.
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
      if let next = scanner.scanCharacters(from: CharacterSet(charactersIn: "MLC"))?.last { command = next }
      switch command {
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
