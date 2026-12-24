import Foundation

/// A streaming reply as sentences to say. Each part of the raw text is said once, as soon as it is whole.
nonisolated enum FreeCallText {
  /// The whole sentences in `text` after `offset` (UTF-8), and where the next ones start. With `ended`, everything left.
  static func next(in text: String, from offset: Int, ended: Bool) -> (pieces: [String], offset: Int) {
    let utf8 = text.utf8
    guard offset < utf8.count, let start = utf8.index(utf8.startIndex, offsetBy: offset).samePosition(in: text) else {
      return ([], offset)
    }
    let rest = text[start...]
    let end = ended ? rest.endIndex : boundary(in: rest)
    guard end > start else { return ([], offset) }
    return (pieces(of: String(text[start..<end])), offset + text[start..<end].utf8.count)
  }

  /// Code and tables are named, not read; links and paths are read as `ListenText` reads them.
  static func pieces(of markdown: String) -> [String] {
    ListenText.pieces(of: ListenText.spoken(from: named(markdown))).map {
      $0.replacing(/[*`#|]+/, with: "").trimmingCharacters(in: .whitespaces)
    }
    .filter { $0.contains { $0.isLetter || $0.isNumber } }
  }

  static let code = "The code is on the screen."
  static let table = "The table is on the screen."
  static let needsInput = "I need an answer from you. It is on the screen."

  /// Only the letters and digits, to tell whether two texts say the same.
  static func letters(_ text: String) -> String {
    String(text.lowercased().filter { $0.isLetter || $0.isNumber })
  }

  static func words(_ text: String) -> [String] {
    text.lowercased().replacing("’", with: "'")
      .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map(String.init)
  }

  private static func named(_ markdown: String) -> String {
    var lines: [Substring] = []
    var inCode = false, inTable = false
    for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if trimmed.hasPrefix("```") {
        if !inCode { lines.append(code[...]) }
        inCode.toggle()
        continue
      }
      if inCode { continue }
      let isRow = trimmed.hasPrefix("|") && trimmed.dropFirst().contains("|")
      if isRow, !inTable { lines.append(table[...]) }
      inTable = isRow
      if !isRow { lines.append(line) }
    }
    return lines.joined(separator: "\n")
  }

  /// The end of the last whole sentence or line, never inside open code or a table still coming.
  private static func boundary(in rest: Substring) -> String.Index {
    var limit = rest.endIndex
    let fences = rest.ranges(of: "```")
    if !fences.count.isMultiple(of: 2), let open = fences.last { limit = open.lowerBound }
    let open = rest[..<limit]
    var end = open.startIndex
    var word = "", inRow = false, atLineStart = true
    for index in open.indices {
      let character = open[index]
      if atLineStart { inRow = character == "|" }
      atLineStart = character == "\n"
      let next = open.index(after: index)
      if character.isNewline {
        // A table is whole only once another line follows it.
        if !inRow || (next < open.endIndex && open[next] != "|") { end = next }
      } else if !inRow, "。！？".contains(character) {
        end = next
      } else if !inRow, ".!?".contains(character), next < open.endIndex, open[next].isWhitespace,
                endsSentence(word) || character != "." {
        end = next
      }
      if character.isWhitespace { word = "" } else { word.append(character) }
    }
    // Code just closed is whole too.
    if let last = fences.last, fences.count.isMultiple(of: 2), last.upperBound <= limit {
      let afterFence = open[last.upperBound...]
      if afterFence.isEmpty || afterFence.first?.isNewline == true { end = max(end, last.upperBound) }
    }
    return end
  }

  /// Not "1." of a list, "e.g." or an initial.
  private static func endsSentence(_ word: String) -> Bool {
    let bare = word.trimmingCharacters(in: .punctuationCharacters)
    return bare.count > 1 && !bare.contains(".") && !bare.allSatisfy(\.isNumber)
      && !["mr", "mrs", "dr", "st", "vs", "etc", "no"].contains(bare.lowercased())
  }
}
