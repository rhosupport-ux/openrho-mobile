import Foundation

/// What a person and the model read of a mail (Android `MailText`). A stranger wrote every word of it.
public struct MailText: Sendable, Equatable {
  public var name: String
  public var address: String
  public var subject: String
  public var at: Date?
  public var words: String

  /// What the model gets of one mail. A longer one says what matters before that, and a phone reads slowly.
  public static let mostWords = 6_000

  /// Who it is from, as the list and a notice show it.
  public var sender: String { name.isEmpty ? address : name }

  public init(_ raw: [UInt8]) {
    let part = Part(raw[...])
    let from = part.head("from") ?? ""
    if let open = from.lastIndex(of: "<") {
      address = Self.oneLine(String(from[from.index(after: open)...].prefix { $0 != ">" }))
      var name = from[..<open].trimmingCharacters(in: .whitespaces)
      if name.count > 1, name.hasPrefix("\""), name.hasSuffix("\"") { name = String(name.dropFirst().dropLast()) }
      self.name = Self.oneLine(Self.decoded(name.replacingOccurrences(of: "\\\"", with: "\"")))
    } else {
      address = Self.oneLine(String(from.prefix { $0 != "(" }))
      name = ""
    }
    subject = Self.oneLine(Self.decoded(part.head("subject") ?? ""))
    at = part.head("date").flatMap(Self.date)
    words = String(Self.words(part).prefix(Self.mostWords))
  }

  /// One line without the signs nobody sees. Those that turn the writing direction can make a
  /// sender or a subject read as something else.
  public static func oneLine(_ text: String) -> String {
    var line = String.UnicodeScalarView()
    var gap = false
    for sign in text.unicodeScalars {
      if sign.properties.generalCategory == .format, sign != "\u{200D}", sign != "\u{200C}" { continue }
      if sign.properties.isWhitespace || sign.properties.generalCategory == .control {
        gap = true
        continue
      }
      if gap, !line.isEmpty { line.append(" ") }
      gap = false
      line.append(sign)
    }
    return String(String(line).prefix(300))
  }

  private static func date(_ text: String) -> Date? {
    var plain = text
    if let open = plain.firstIndex(of: "(") { plain = String(plain[..<open]) }
    if let comma = plain.firstIndex(of: ",") { plain = String(plain[plain.index(after: comma)...]) }
    var parts = plain.split(whereSeparator: \.isWhitespace).map(String.init)
    guard parts.count >= 5 else { return nil }
    if ["GMT", "UT", "UTC", "Z"].contains(parts[4].uppercased()) { parts[4] = "+0000" }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(secondsFromGMT: 0)
    format.dateFormat = parts[3].split(separator: ":").count == 2 ? "d MMM yyyy H:mm Z" : "d MMM yyyy H:mm:ss Z"
    return format.date(from: parts[..<5].joined(separator: " "))
  }

  // MARK: The words of a mail

  private static func words(_ mail: Part) -> String {
    var parts: [Part] = []
    collect(mail, into: &parts, depth: 0)
    let plain = tidy(parts.first { $0.kind == "text/plain" }?.text() ?? "")
    return plain.isEmpty ? tidy(withoutMarkup(parts.first { $0.kind == "text/html" }?.text() ?? "")) : plain
  }

  private static func collect(_ part: Part, into parts: inout [Part], depth: Int) {
    if part.kind.hasPrefix("multipart/"), depth < 8 {
      for inner in part.parts() { collect(inner, into: &parts, depth: depth + 1) }
    } else if part.kind.hasPrefix("text/"), part.head("content-disposition")?.lowercased().hasPrefix("attachment") != true {
      parts.append(part)
    }
  }

  /// One space between words, one empty line between paragraphs.
  private static func tidy(_ text: String) -> String {
    var lines: [String] = []
    for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = line.split { $0 == " " || $0 == "\t" || $0 == "\u{A0}" }.joined(separator: " ")
      if line.isEmpty, lines.last?.isEmpty ?? true { continue }
      lines.append(line)
    }
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func withoutMarkup(_ html: String) -> String {
    let signs = Array(html.unicodeScalars)
    var out = String.UnicodeScalarView()
    var at = 0
    func isAt(_ text: String, _ from: Int) -> Bool {
      let text = Array(text.unicodeScalars)
      guard from + text.count <= signs.count else { return false }
      return zip(signs[from...], text).allSatisfy { $0.properties.lowercaseMapping == $1.properties.lowercaseMapping }
    }
    func skip(past text: String) {
      while at < signs.count, !isAt(text, at) { at += 1 }
      at = min(signs.count, at + text.unicodeScalars.count)
    }
    while at < signs.count {
      let sign = signs[at]
      if sign == "<" {
        if isAt("<!--", at) { skip(past: "-->"); continue }
        var end = at + 1
        while end < signs.count, signs[end] == "/" || signs[end].properties.isAlphabetic || ("0"..."9").contains(signs[end]) { end += 1 }
        let name = String(String.UnicodeScalarView(signs[(at + 1)..<end])).lowercased()
        skip(past: ">")
        if ["script", "style", "head", "title"].contains(name) {
          skip(past: "</\(name)")
          skip(past: ">")
        }
        out.append(["br", "br/", "/p", "/div", "/tr", "/li", "/h1", "/h2", "/h3", "/h4", "/h5", "/h6"].contains(name) ? "\n" : " ")
      } else if sign == "&", let end = signs[at...].prefix(10).firstIndex(of: ";"), let said = character(String(String.UnicodeScalarView(signs[(at + 1)..<end]))) {
        out.append(contentsOf: said.unicodeScalars)
        at = end + 1
      } else {
        out.append(sign.properties.isWhitespace ? " " : sign)
        at += 1
      }
    }
    return String(out)
  }

  private static func character(_ name: String) -> String? {
    if name.lowercased().hasPrefix("#x") { return UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
    if name.hasPrefix("#") { return UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
    return [
      "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "euro": "€", "pound": "£",
      "ndash": "–", "mdash": "–", "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“",
    ][name.lowercased()]
  }

  // MARK: Letters

  /// `=?UTF-8?B?…?=` in a subject or a name (RFC 2047).
  static func decoded(_ text: String) -> String {
    var result = "", bytes: [UInt8] = [], set = ""
    var rest = text[...]
    func flush() {
      if !bytes.isEmpty { result += string(bytes, charset: set) }
      bytes = []
    }
    while let start = rest.range(of: "=?") {
      let words = rest[start.upperBound...].split(separator: "?", maxSplits: 3, omittingEmptySubsequences: false)
      guard words.count == 4, words[3].hasPrefix("="), words[1].count == 1, "BbQq".contains(words[1]), !words[2].contains(where: \.isWhitespace) else {
        flush()
        result += rest[..<start.upperBound]
        rest = rest[start.upperBound...]
        continue
      }
      let before = rest[..<start.lowerBound]
      // Between two such words a space only separates them; a letter may even be cut in two.
      let follows = !bytes.isEmpty && before.allSatisfy(\.isWhitespace)
      let name = words[0].prefix { $0 != "*" }.lowercased()
      if !follows || name != set { flush() }
      if !follows { result += before }
      set = name
      bytes += words[1].uppercased() == "B" ? base64(words[2].utf8) : quotedPrintable(Array(words[2].replacingOccurrences(of: "_", with: " ").utf8)[...])
      rest = words[3].dropFirst()
    }
    flush()
    return result + rest
  }

  static func string(_ bytes: [UInt8], charset: String?) -> String {
    let name = (charset ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")).lowercased()
    guard !["", "utf-8", "utf8", "us-ascii", "ascii"].contains(name), let encoding = encoding(name) else { return String(decoding: bytes, as: UTF8.self) }
    return String(bytes: bytes, encoding: encoding) ?? String(decoding: bytes, as: UTF8.self)
  }

  private static func encoding(_ name: String) -> String.Encoding? {
    switch name {
    // As every mail program does: what calls itself ISO-8859-1 is often Windows' own.
    case "iso-8859-1", "latin1", "windows-1252", "cp1252": return .windowsCP1252
    case "iso-8859-2": return .isoLatin2
    case "windows-1250": return .windowsCP1250
    case "windows-1251": return .windowsCP1251
    case "windows-1253": return .windowsCP1253
    case "windows-1254": return .windowsCP1254
    case "shift_jis": return .shiftJIS
    case "iso-2022-jp": return .iso2022JP
    case "euc-jp": return .japaneseEUC
    case "utf-16": return .utf16
    default:
      #if canImport(Darwin)
        let found = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        return found == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(found))
      #else
        return nil
      #endif
    }
  }

  /// Forgives line breaks and a cut end, as a mail read only in part has them.
  static func base64(_ bytes: some Sequence<UInt8>) -> [UInt8] {
    var out: [UInt8] = [], bits: UInt32 = 0, count = 0
    for byte in bytes {
      let value: UInt8
      switch byte {
      case UInt8(ascii: "A")...UInt8(ascii: "Z"): value = byte - 65
      case UInt8(ascii: "a")...UInt8(ascii: "z"): value = byte - 71
      case UInt8(ascii: "0")...UInt8(ascii: "9"): value = byte + 4
      case UInt8(ascii: "+"): value = 62
      case UInt8(ascii: "/"): value = 63
      case UInt8(ascii: "="): return out
      default: continue
      }
      bits = bits << 6 | UInt32(value)
      count += 6
      if count >= 8 {
        count -= 8
        out.append(UInt8(truncatingIfNeeded: bits >> UInt32(count)))
      }
    }
    return out
  }

  static func quotedPrintable(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
    func hex(_ byte: UInt8) -> UInt8? { Character(Unicode.Scalar(byte)).hexDigitValue.map(UInt8.init) }
    var out: [UInt8] = [], at = bytes.startIndex
    while at < bytes.endIndex {
      let left = bytes.endIndex - at
      guard bytes[at] == UInt8(ascii: "=") else {
        out.append(bytes[at])
        at += 1
        continue
      }
      if left > 1, bytes[at + 1] == 10 {
        at += 2
      } else if left > 2, bytes[at + 1] == 13, bytes[at + 2] == 10 {
        at += 3
      } else if left > 2, let high = hex(bytes[at + 1]), let low = hex(bytes[at + 2]) {
        out.append(high << 4 | low)
        at += 3
      } else {
        out.append(bytes[at])
        at += 1
      }
    }
    return out
  }

  /// A mail or a part of it: its head lines, and the bytes after the first empty line.
  private struct Part {
    private var heads: [(name: String, text: String)] = []
    private var body: ArraySlice<UInt8>

    init(_ bytes: ArraySlice<UInt8>) {
      var lines: [String] = [], at = bytes.startIndex
      while at < bytes.endIndex {
        let end = bytes[at...].firstIndex(of: 10) ?? bytes.endIndex
        var line = bytes[at..<end]
        at = min(end + 1, bytes.endIndex)
        if line.last == 13 { line.removeLast() }
        if line.isEmpty { break }
        let text = String(decoding: line, as: UTF8.self)
        if line.first == 32 || line.first == 9, !lines.isEmpty { lines[lines.count - 1] += " " + text.trimmingCharacters(in: .whitespaces) } else { lines.append(text) }
      }
      body = bytes[at...]
      heads = lines.compactMap { line in
        guard let colon = line.firstIndex(of: ":") else { return nil }
        return (line[..<colon].trimmingCharacters(in: .whitespaces).lowercased(), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
      }
    }

    var kind: String {
      let kind = (head("content-type") ?? "").prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
      return kind.isEmpty ? "text/plain" : kind
    }

    func head(_ name: String) -> String? { heads.first { $0.name == name }?.text }

    /// `boundary="…"` behind the kind.
    private func setting(_ name: String) -> String? {
      var rest = (head("content-type") ?? "").drop { $0 != ";" }.dropFirst()
      while !rest.isEmpty {
        let key = rest.prefix { $0 != "=" && $0 != ";" }
        rest = rest[key.endIndex...]
        var value: Substring = ""
        if rest.first == "=" {
          rest = rest.dropFirst().drop(while: \.isWhitespace)
          if rest.first == "\"" {
            value = rest.dropFirst().prefix { $0 != "\"" }
            rest = rest[value.endIndex...].dropFirst()
          } else {
            value = rest.prefix { $0 != ";" && !$0.isWhitespace }
            rest = rest[value.endIndex...]
          }
        }
        if key.trimmingCharacters(in: .whitespaces).lowercased() == name { return String(value) }
        rest = rest.drop { $0 != ";" }.dropFirst()
      }
      return nil
    }

    func text() -> String {
      let plain = switch (head("content-transfer-encoding") ?? "").lowercased() {
      case "base64": MailText.base64(body)
      case "quoted-printable": MailText.quotedPrintable(body)
      default: Array(body)
      }
      return MailText.string(plain, charset: setting("charset"))
    }

    func parts() -> [Part] {
      guard let mark = setting("boundary") else { return [] }
      let open = Array("--\(mark)".utf8), close = open + Array("--".utf8)
      var parts: [Part] = [], start: Int?, at = body.startIndex
      while at < body.endIndex {
        let end = body[at...].firstIndex(of: 10) ?? body.endIndex
        var line = body[at..<end]
        while let last = line.last, last == 13 || last == 32 || last == 9 { line.removeLast() }
        if line.elementsEqual(open) || line.elementsEqual(close) {
          if let start { parts.append(Part(body[start..<max(start, at)])) }
          start = min(end + 1, body.endIndex)
          if line.elementsEqual(close) { return parts }
        }
        at = end + 1
      }
      // The end is missing when only the beginning of a long mail was read.
      if let start, start < body.endIndex { parts.append(Part(body[start...])) }
      return parts
    }
  }
}
