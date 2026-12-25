import Sharing
import SwiftUI

/// Settings › Language: the languages the app speaks, each in its own words.
/// Under the ones nobody who speaks them has read, a line says so.
struct LanguageSettingsView: View {
  @Shared(.appLanguage) private var code = ""
  @Shared(.appTheme) private var appTheme = .openrho
  @Shared(.appearanceColorScheme) private var appearanceColorScheme = .system
  @Environment(\.colorScheme) private var systemColorScheme
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var query = ""

  private var surface: SettingsThemeSurface {
    SettingsThemeSurface(theme: appTheme, appearance: appearanceColorScheme, system: systemColorScheme, contrast: contrast)
  }

  var body: some View {
    let languages = AppLanguage.matching(query)
    let suggested = query.isEmpty ? AppLanguage.suggested() : []
    List {
      if query.isEmpty {
        Section {
          row(title: Text("System Default"), note: nil, selected: code.isEmpty) { choose("") }
        }
      }
      if !suggested.isEmpty {
        Section {
          ForEach(suggested) { language in row(language) }
        } header: {
          Text("Suggested").foregroundStyle(surface.secondaryText)
        }
      }
      Section {
        ForEach(languages) { language in row(language) }
      } header: {
        Text("All Languages").foregroundStyle(surface.secondaryText)
      }
      if languages.isEmpty {
        ContentUnavailableView.search(text: query)
      }
    }
    .listSectionSpacing(.compact)
    .scrollContentBackground(.hidden)
    .background(surface.groupedCanvas.ignoresSafeArea())
    .tint(surface.accent)
    .searchable(text: $query, prompt: Text("Search Languages"))
    .navigationTitle("Language")
    .screenName("Settings › Language")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func row(_ language: AppLanguage) -> some View {
    row(
      title: Text(verbatim: language.nativeName).environment(\.locale, Locale(identifier: language.code)),
      note: language.madeByMachine ? Text("Made by a machine. Tell us what is off.") : nil,
      selected: code == language.code,
      choose: { choose(language.code) }
    )
    .accessibilityIdentifier("language-\(language.code)")
  }

  private func row<Title: View>(title: Title, note: Text?, selected: Bool, choose: @escaping () -> Void) -> some View {
    Button(action: choose) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          title.foregroundStyle(surface.primaryText)
          if let note { note.font(.footnote).foregroundStyle(surface.secondaryText) }
        }
        Spacer(minLength: 8)
        if selected { Image(systemName: "checkmark").foregroundStyle(surface.accent).accessibilityHidden(true) }
      }
      .frame(minHeight: 44)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .listRowBackground(surface.groupedCard)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func choose(_ next: String) {
    $code.withLock { $0 = next }
    AppLanguage.remember(next)
  }
}
