import Foundation
import Sharing
import SwiftUI

/// The language the person picked inside the app. Empty means the iPhone's own list decides.
extension SharedKey where Self == AppStorageKey<String>.Default {
  nonisolated static var appLanguage: Self {
    Self[.appStorage("app-language"), default: ""]
  }
}

/// One language the app speaks. The code is the one the string catalog names.
nonisolated struct AppLanguage: Identifiable, Hashable, Sendable {
  let code: String

  var id: String { code }

  /// The language in its own words, as its readers know it.
  var nativeName: String {
    let locale = Locale(identifier: code)
    let name = locale.localizedString(forIdentifier: code) ?? locale.localizedString(forLanguageCode: code) ?? code
    return name.prefix(1).uppercased(with: locale) + name.dropFirst()
  }

  /// No native speaker has read these: a machine-made line says so under them.
  /// Take a language out of the set when someone who speaks it has read it.
  var madeByMachine: Bool { Self.machineMade.contains(code) }

  static let machineMade: Set<String> = [
    "am", "az", "bn", "bs", "dz", "et", "fo", "hy", "id", "is", "ka", "km", "lo", "lt", "lv", "mk", "mn", "ms", "my",
    "ne", "si", "sl", "sq", "sr", "tg", "tk", "uz",
  ]

  /// English first in the catalog, then the 56 the Android app speaks.
  static let all: [AppLanguage] = [
    "en", "am", "az", "bg", "bn", "bs", "ca", "cs", "da", "de", "dz", "el", "es", "et", "fi", "fo", "fr", "hi", "hr", "hu",
    "hy", "id", "is", "it", "ja", "ka", "km", "ko", "lo", "lt", "lv", "mk", "mn", "ms", "my", "nb", "ne", "nl", "pl",
    "pt-BR", "ro", "ru", "si", "sk", "sl", "sq", "sr", "sv", "tg", "th", "tk", "tr", "uk", "uz", "vi", "zh-Hans", "zh-Hant",
  ].map(AppLanguage.init(code:))

  static func matching(_ query: String) -> [AppLanguage] {
    let wanted = folded(query.trimmingCharacters(in: .whitespacesAndNewlines))
    let sorted = all.sorted { $0.nativeName.localizedStandardCompare($1.nativeName) == .orderedAscending }
    guard !wanted.isEmpty else { return sorted }
    let english = Locale(identifier: "en")
    return sorted.filter { language in
      [language.nativeName, english.localizedString(forIdentifier: language.code) ?? "", language.code]
        .contains { folded($0).contains(wanted) }
    }
  }

  /// The languages on the iPhone's own list that the app speaks, in the order the iPhone lists them.
  static func suggested(preferred: [String] = Locale.preferredLanguages) -> [AppLanguage] {
    var result: [AppLanguage] = []
    for tag in preferred {
      let wanted = Locale(identifier: tag)
      let match = all.first { language in
        let have = Locale(identifier: language.code)
        guard have.language.languageCode == wanted.language.languageCode else { return false }
        if let script = wanted.language.script, let own = have.language.script { return script == own }
        if let own = have.language.script { return own == defaultScript(of: wanted) }
        return true
      }
      if let match, !result.contains(match) { result.append(match) }
    }
    return result
  }

  private static func defaultScript(of locale: Locale) -> Locale.Script? {
    guard locale.language.languageCode?.identifier == "zh" else { return nil }
    let region = locale.region?.identifier
    return region == "TW" || region == "HK" || region == "MO" ? Locale.Script("Hant") : Locale.Script("Hans")
  }

  private static func folded(_ text: String) -> String {
    text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
  }

  /// Makes the choice stick: SwiftUI follows it at once, everything else at the next launch.
  static func remember(_ code: String) {
    if code.isEmpty {
      UserDefaults.standard.removeObject(forKey: "AppleLanguages")
    } else {
      UserDefaults.standard.set([code], forKey: "AppleLanguages")
    }
  }
}

/// Puts the chosen language under every screen.
private struct AppLanguageModifier: ViewModifier {
  @Shared(.appLanguage) private var code = ""

  func body(content: Content) -> some View {
    content.environment(\.locale, code.isEmpty ? .autoupdatingCurrent : Locale(identifier: code))
  }
}

extension View {
  func appLanguage() -> some View { modifier(AppLanguageModifier()) }
}
