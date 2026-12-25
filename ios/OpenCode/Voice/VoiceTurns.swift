import Foundation
import Sharing

/// Settings › Voice › Takes turns: how a Realtime call knows that the person
/// has finished. The other voice models decide it themselves and take no
/// setting. `pause` (ms) and `loudness` (percent) count in `.simple` only.
nonisolated struct VoiceTurns: Equatable, Sendable, RawRepresentable {
  enum Mode: String, Sendable {
    /// A pause ends the turn.
    case simple
    /// The model hears whether the sentence is finished.
    case smart
  }

  static let normalPause = 600
  static let normalLoudness = 50
  static let pauses = 200...2000
  static let loudnesses = 30...90

  var mode = Mode.smart
  var pause = Self.normalPause
  var loudness = Self.normalLoudness

  init(mode: Mode = .smart, pause: Int = Self.normalPause, loudness: Int = Self.normalLoudness) {
    self.mode = mode
    self.pause = pause
    self.loudness = loudness
  }

  /// `simple 900 50`
  init?(rawValue: String) {
    let parts = rawValue.split(separator: " ")
    guard parts.count == 3, let mode = Mode(rawValue: String(parts[0])), let pause = Int(parts[1]), let loudness = Int(parts[2]) else { return nil }
    self.init(mode: mode, pause: pause, loudness: loudness)
  }

  var rawValue: String { "\(mode.rawValue) \(pause) \(loudness)" }

  var isNormal: Bool { pause == Self.normalPause && loudness == Self.normalLoudness }

  func detection(eagerness: String) -> RealtimeJSON {
    var values: [String: RealtimeJSON] = ["create_response": .bool(true), "interrupt_response": .bool(true)]
    switch mode {
    case .smart:
      values["type"] = .string("semantic_vad")
      values["eagerness"] = .string(eagerness)
    case .simple:
      values["type"] = .string("server_vad")
      values["threshold"] = .number(Double(min(max(loudness, Self.loudnesses.lowerBound), Self.loudnesses.upperBound)) / 100)
      values["silence_duration_ms"] = .number(Double(min(max(pause, Self.pauses.lowerBound), Self.pauses.upperBound)))
    }
    return .object(values)
  }
}

extension SharedKey where Self == AppStorageKey<VoiceTurns>.Default {
  /// Settings › Voice › Takes turns, for the next call.
  nonisolated static var voiceTurns: Self {
    Self[.appStorage("voice-turns"), default: VoiceTurns()]
  }
}
