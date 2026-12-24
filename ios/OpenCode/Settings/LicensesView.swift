import SwiftUI

/// Settings › Open-Source Licenses: the notices of everything the app is built
/// from, one plain text written by `tools/licenses.py`.
struct LicensesView: View {
  @State private var parts: [String] = []

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 28) {
        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
          Text(part)
            .font(.footnote)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .padding()
    }
    .navigationTitle("Open-Source Licenses")
    .navigationBarTitleDisplayMode(.inline)
    .screenName("Settings › Open-Source Licenses")
    .task { parts = Self.parts() }
  }

  /// One part per license, so a long text is laid out as it scrolls in.
  nonisolated static func parts(in bundle: Bundle = .main) -> [String] {
    guard let url = bundle.url(forResource: "licenses", withExtension: "txt"),
          let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
    return text.components(separatedBy: String(repeating: "─", count: 24))
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }
}

/// The row that opens it, in Settings and in About.
struct LicensesRow: View {
  var body: some View {
    NavigationLink { LicensesView() } label: {
      SettingsRow("Open-Source Licenses", symbol: "doc.text.fill", color: .gray)
    }
    .accessibilityIdentifier("settings-licenses")
  }
}
