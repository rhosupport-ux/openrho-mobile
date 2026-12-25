import AVFoundation
import Foundation
import Sharing

extension SharedKey where Self == AppStorageKey<String>.Default {
  /// The voice Listen reads replies with, by its system identifier. Empty is
  /// the voice iOS picks for the language.
  nonisolated static var listenVoice: Self {
    Self[.appStorage("listen-voice"), default: ""]
  }
}

extension SharedKey where Self == AppStorageKey<Double>.Default {
  /// How fast Listen reads: one of `ListenPlace.speeds`.
  nonisolated static var listenSpeed: Self {
    Self[.appStorage("listen-speed"), default: 1]
  }
}

extension SharedKey where Self == AppStorageKey<Bool>.Default {
  /// Read Answers Aloud: each finished answer of the session in front is read
  /// by itself. One truth for Settings › Voice and the session's menu.
  nonisolated static var readsAnswersAloud: Self {
    Self[.appStorage("listen-reads-answers"), default: false]
  }
}

/// A voice on this device that Listen can read with.
nonisolated struct ListenVoice: Equatable, Identifiable, Sendable {
  enum Quality: Int, Comparable, Sendable {
    case standard, enhanced, premium

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var title: String? {
      switch self {
      case .standard: nil
      case .enhanced: "Enhanced"
      case .premium: "Premium"
      }
    }
  }

  var id: String
  var name: String
  /// BCP 47, such as "en-US".
  var language: String
  var quality: Quality = .standard
  /// Downloaded with the models, not one of iOS's.
  var isDownloaded = false

  /// The accent, and the quality when it's better than standard.
  func detail(locale: Locale = .current) -> String {
    if isDownloaded { return "Downloaded · reads English" }
    let region = Locale(identifier: language).region.flatMap { locale.localizedString(forRegionCode: $0.identifier) }
    return [region, quality.title].compactMap { $0 }.joined(separator: " · ")
  }

  /// The voices that speak `language`, the best-sounding first.
  static func speaking(_ language: String, of voices: [Self]) -> [Self] {
    let code = Locale(identifier: language).language.languageCode
    return voices
      .filter { Locale(identifier: $0.language).language.languageCode == code }
      .sorted { a, b in
        a.quality == b.quality ? a.name.localizedStandardCompare(b.name) == .orderedAscending : a.quality > b.quality
      }
  }

  /// What this device has for the person's language, without the joke voices.
  /// Off the main actor: the first ask loads the system's list.
  @concurrent
  static func installed() async -> [Self] {
    let voices = AVSpeechSynthesisVoice.speechVoices()
      .filter { !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
      .map { voice in
        let quality: Quality = switch voice.quality {
        case .premium: .premium
        case .enhanced: .enhanced
        default: .standard
        }
        return ListenVoice(id: voice.identifier, name: voice.name, language: voice.language, quality: quality)
      }
    let fitting = speaking(Locale.preferredLanguages.first ?? "en-US", of: voices)
    guard await PhoneVoice.folder() != nil else { return fitting }
    return [ListenVoice(id: PhoneVoice.id, name: PhoneVoice.name, language: "en", isDownloaded: true)] + fitting
  }
}
