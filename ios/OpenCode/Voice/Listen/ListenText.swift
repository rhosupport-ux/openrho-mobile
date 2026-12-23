import Foundation
import NaturalLanguage

/// What a reply's Listen button does to the words: code fences collapse to a
/// sentence and the markdown skin comes off (the voice delegator's cleaner), then
/// addresses, paths and tables become what a person would say.
nonisolated enum ListenText {
  static func spoken(from markdown: String) -> String {
    readable(VoiceSessionDelegator.spokenReply(from: markdown))
  }

  /// The sentences to read, in order. A line ends one whether or not it has a full
  /// stop, so headings and list items get their pause, and the first sound waits for
  /// one sentence rather than the whole reply.
  static func pieces(of text: String) -> [String] {
    text.split(separator: "\n").flatMap { line -> [String] in
      let line = String(line)
      let tokenizer = NLTokenizer(unit: .sentence)
      tokenizer.string = line
      return tokenizer.tokens(for: line.startIndex..<line.endIndex).map {
        line[$0].trimmingCharacters(in: .whitespaces)
      }
    }
    .filter { $0.contains { $0.isLetter || $0.isNumber } }
  }

  /// `https://www.example.com/a/b?c` is “example.com”, `C:\Users\me\notes.md` and
  /// `/home/me/notes.md` are “notes.md”, a table row is its cells, a rule is nothing.
  static func readable(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
      var line = String(line)
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if !trimmed.isEmpty, trimmed.allSatisfy({ "|-:=*_ ".contains($0) }) { return nil }
      if trimmed.hasPrefix("|"), trimmed.hasSuffix("|") {
        line = trimmed.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
      }
      line = line.replacing(/<?\b(?:https?|ftp):\/\/(?:www\.)?(?<host>[^\s\/?#<>()"“”]+)(?:[\/?#][^\s<>()"“”]*)?>?/) { match in
        let whole = String(match.output.0)
        // A full stop or comma after the address belongs to the sentence.
        let host = String(match.output.host)
        let end = whole.last.map { ".,;:!".contains($0) ? String($0) : "" } ?? ""
        return host.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!")) + end
      }
      line = line.replacing(/\b[A-Za-z]:\\(?:[^\\\s"“”<>|]+(?: [^\\\s"“”<>|]+)*\\)*(?<name>[^\\\s"“”<>|]+)/) { String($0.output.name) }
      line = line.replacing(/(?<lead>^|[\s("“'])~?(?:\/[\w.@+\-]+)+\/(?<name>[\w.@+\-]+)\/?/) { String($0.output.lead) + String($0.output.name) }
      line = line.replacing(/(?<lead>^|[\s("“'])(?:[\w.@+\-]+\/){2,}(?<name>[\w.@+\-]+)/) { match in
        let whole = String(match.output.0)
        // 12/22/2026 is a date.
        return whole.contains(where: \.isLetter) ? String(match.output.lead) + String(match.output.name) : whole
      }
      return line
    }
    .joined(separator: "\n")
  }
}
