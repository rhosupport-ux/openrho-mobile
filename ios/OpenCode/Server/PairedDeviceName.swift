import Foundation

/// What a computer's list of paired devices calls this one. iOS keeps the name
/// a person gave their phone to itself, so it is the model: "iPhone 17 Pro".
nonisolated enum PairedDeviceName {
  /// Named once, when a pairing code is redeemed.
  static let nameHeader = "X-OpenCode-Device-Name"
  /// On every request: a phone paired before this shows its model too.
  static let modelHeader = "X-OpenRho-Device-Model"

  /// The model behind an identifier such as `iPhone18,1`; an unknown one, a newer phone's, by its kind alone.
  static func title(model identifier: String) -> String {
    if identifier.hasPrefix("iPad") { return "iPad" }
    guard identifier.hasPrefix("iPhone") else { return "iPhone" }
    return ["iPhone", models[String(identifier.dropFirst("iPhone".count))]].compactMap { $0 }.joined(separator: " ")
  }

  private static let models = [
    "12,1": "11", "12,3": "11 Pro", "12,5": "11 Pro Max", "12,8": "SE", "13,1": "12 mini", "13,2": "12",
    "13,3": "12 Pro", "13,4": "12 Pro Max", "14,2": "13 Pro", "14,3": "13 Pro Max", "14,4": "13 mini", "14,5": "13",
    "14,6": "SE", "14,7": "14", "14,8": "14 Plus", "15,2": "14 Pro", "15,3": "14 Pro Max", "15,4": "15",
    "15,5": "15 Plus", "16,1": "15 Pro", "16,2": "15 Pro Max", "17,1": "16 Pro", "17,2": "16 Pro Max", "17,3": "16",
    "17,4": "16 Plus", "17,5": "16e", "18,1": "17 Pro", "18,2": "17 Pro Max", "18,3": "17", "18,4": "Air",
  ]

  /// This device's model, as a person reads it ("iPhone 17 Pro").
  static let current: String = {
    var system = utsname()
    uname(&system)
    let machine = withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    return title(model: ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine)
  }()

  /// This device's model, percent-encoded for a header.
  static let encoded: String = current.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? current
}
