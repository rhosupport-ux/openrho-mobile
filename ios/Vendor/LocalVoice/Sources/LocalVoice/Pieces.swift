import Foundation

/// The engine makes all of a piece before any of it can be heard, so it gets one sentence at a time, and a long first
/// sentence up to its first pause: the first words start while the rest is still being made.
func pieces(_ text: String) -> [String] {
    let sentences = split(text.trimmingCharacters(in: .whitespacesAndNewlines), on: "(?<=[.!?…])\\s+")
    guard let first = sentences.first else { return [] }
    let whole = first as NSString
    // A first sentence longer than this is worth cutting.
    if whole.length <= 40 { return sentences }
    // A pause sooner than this leaves a scrap that sounds broken on its own.
    guard let pause = matches("[,;:—]\\s+", in: first).first(where: { $0.location >= 12 }) else { return sentences }
    let head = whole.substring(to: pause.location + 1)
    return [head, whole.substring(from: NSMaxRange(pause))] + sentences.dropFirst()
}

/// Seconds of sound for each second of making it.
func paceOf(samples: Int, rate: Int, seconds: TimeInterval) -> Float? {
    samples == 0 || seconds <= 0 ? nil : Float(Double(samples) / Double(rate) / seconds)
}

private func matches(_ pattern: String, in text: String) -> [NSRange] {
    let expression = try! NSRegularExpression(pattern: pattern)
    let all = NSRange(location: 0, length: (text as NSString).length)
    return expression.matches(in: text, range: all).map(\.range)
}

private func split(_ text: String, on pattern: String) -> [String] {
    let whole = text as NSString
    var parts: [String] = []
    var from = 0
    for gap in matches(pattern, in: text) {
        parts.append(whole.substring(with: NSRange(location: from, length: gap.location - from)))
        from = NSMaxRange(gap)
    }
    parts.append(whole.substring(from: from))
    return parts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
}
