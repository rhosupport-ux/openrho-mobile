import Foundation

/// Where a reading is in its `pieces`, counted in letters (UTF-16, as the synthesizer
/// counts): a device's voice says how long a reply takes only by reading it. Seconds are
/// letters at the pace this voice reads.
nonisolated struct ListenPlace: Sendable {
  static let speeds: [Double] = [1, 1.25, 1.5, 2]
  private static let usualPace = 15.0

  let pieces: [String]
  private let lengths: [Int]
  /// The piece being read, and the letter of the word in it.
  private(set) var piece = 0
  private(set) var letter = 0
  private var letters = 0
  private var seconds = 0.0

  init(pieces: [String]) {
    self.pieces = pieces
    lengths = pieces.map(\.utf16.count)
  }

  var isOver: Bool { piece == pieces.count }

  /// How much was read, 0 to 1.
  var progress: Double {
    let total = lengths.reduce(0, +)
    return total == 0 ? 1 : Double(before + letter) / Double(total)
  }

  private var before: Int { lengths.prefix(piece).reduce(0, +) }

  mutating func reach(_ piece: Int, _ letter: Int) {
    self.piece = piece
    self.letter = letter
  }

  /// A sentence read from `from` to its end in `took` seconds at `speed`: how fast this voice reads.
  mutating func measure(_ piece: Int, from: Int, took: Double, speed: Double) {
    letters += lengths[piece] - from
    seconds += took * speed
  }

  /// Letters in a second at normal speed: what was heard, once there is enough of it.
  private var pace: Double { seconds < 3 ? Self.usualPace : Double(letters) / seconds }

  /// So many seconds of listening on or back, to the start of a word; past the end it is over.
  mutating func move(_ seconds: Double, speed: Double) {
    var left = max(0, before + letter + Int(seconds * pace * speed))
    for (at, length) in lengths.enumerated() {
      if left < length {
        let head = pieces[at].utf16.prefix(left + 1)
        return reach(at, head.lastIndex(of: 32).map { pieces[at].utf16.distance(from: head.startIndex, to: $0) + 1 } ?? 0)
      }
      left -= length
    }
    reach(pieces.count, 0)
  }

  /// What is left to read of a piece.
  func rest(of piece: Int) -> String {
    let whole = pieces[piece]
    return piece == self.piece ? String(whole.utf16.dropFirst(letter)) ?? whole : whole
  }

  static func faster(_ speed: Double) -> Double { speeds.first { $0 > speed } ?? speeds[0] }
}
