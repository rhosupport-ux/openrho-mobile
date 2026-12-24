// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ledger.json.
import SwiftUI
import UIKit

/// Settings › About in the App Store build, where it stands in for Developer
/// (docs/releasing.md#app-store-build): the version, the privacy policy and
/// support links, and the on-device diagnostics recorder with its export.
/// Nothing on it uploads anything. `DiagnosticsView` hosts it.
struct AboutView: View {
  @Binding var recordsDiagnostics: Bool
  let diagnostics: DiagnosticsClient

  var body: some View {
    List {
      Section {
        LabeledContent("Version", value: AppVersion.current.version)
          .accessibilityIdentifier("about-version")
        LabeledContent("Build", value: AppVersion.current.build)
          .accessibilityIdentifier("about-build")
      }
      .textSelection(.enabled)
      Section {
        Link(destination: AppLinks.privacyPolicy) {
          SettingsRow("Privacy Policy", symbol: "hand.raised.fill", color: .blue)
        }
        .accessibilityIdentifier("about-privacy-policy")
        LicensesRow()
        EmailSupportRow(title: "Support", symbol: "questionmark.bubble.fill")
          .accessibilityIdentifier("about-support")
      }
      .foregroundStyle(.primary)
      Section {
        Toggle("Record Diagnostics", isOn: $recordsDiagnostics)
          .accessibilityIdentifier("Record diagnostics")
        NavigationLink { DiagnosticsTroubleshootingView(diagnostics: diagnostics) } label: {
          SettingsRow("Troubleshooting", symbol: "waveform.path.ecg", color: .teal)
        }
        .accessibilityIdentifier("diagnostics-troubleshooting")
      } header: {
        Text("Diagnostics")
      } footer: {
        Text("Keeps timing and network details on this \(ThisDevice.name) for troubleshooting. Nothing is sent unless you share it.")
      }
    }
    .listSectionSpacing(.compact)
    .navigationTitle("About")
    .screenName("Settings › About")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Where Settings' policy and help links go.
nonisolated enum AppLinks {
  static let privacyPolicy = URL(string: "https://rhobear.ai/privacy.html#p-openrho")!
  /// OpenRho desktop's page, sent to the computer it should run on.
  static let download = URL(string: "https://rhobear.ai/openrho")!
  static let supportAddress = "support@rhobear.ai"
  static let support = URL(string: "mailto:\(supportAddress)")!
}

/// OpenRho's support path (there is no feedback form): opens a mail app to `AppLinks.support`.
/// The address is on the row and in its menu to copy; with no mail app, it is copied and an
/// alert says so, rather than the tap doing nothing.
struct EmailSupportRow: View {
  var title = "Email Support"
  var symbol = "envelope.fill"
  @Environment(\.openURL) private var openURL
  @State private var copiedWithoutMail = false

  var body: some View {
    Button {
      openURL(AppLinks.support) { accepted in
        guard !accepted else { return }
        UIPasteboard.general.string = AppLinks.supportAddress
        copiedWithoutMail = true
      }
    } label: {
      SettingsRow(title, symbol: symbol, color: .green, value: AppLinks.supportAddress)
    }
    .foregroundStyle(.primary)
    .contextMenu {
      Button("Copy Address", systemImage: "doc.on.doc") { UIPasteboard.general.string = AppLinks.supportAddress }
    }
    .alert("No Mail App", isPresented: $copiedWithoutMail) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("\(AppLinks.supportAddress) was copied. Paste it into any email app to reach us.")
    }
  }
}
