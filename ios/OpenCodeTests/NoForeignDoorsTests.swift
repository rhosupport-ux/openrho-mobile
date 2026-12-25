import Foundation
import Testing
@testable import OpenCode

/// OpenRho opens nothing at, and sends nothing to, the companies it was forked from (decided
/// 25 Dec 2026). Fails when a source file of the app names one of their addresses again.
/// License notices live in `Licenses/` and the credit line at the top of a file names a
/// repository, not an address; neither is meant here.
struct NoForeignDoorsTests {
  static let foreign = ["opencode.ai", "anomalyco.workers", "kitlangton.com", "anoma.ly"]
  /// Reads a pairing link a person pastes or scans; it never opens the address.
  static let reader = "OpenCode/Server/OpenCodePairingLink.swift"

  @Test func noSourceFileNamesAForeignAddress() throws {
    let root = try resolveRepoRoot().resolvingSymlinksInPath()
    var read = 0
    var found: [String] = []
    for folder in ["OpenCode", "OpenCodeShare", "OpenCodeWidgets", "OpenCodeNotifications", "Vendor"] {
      let files = try #require(FileManager.default.enumerator(
        at: root.appending(path: folder), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
      ))
      for case let file as URL in files
      where ["swift", "plist", "strings", "xcstrings", "json", "html", "js", "entitlements", "m", "h"].contains(file.pathExtension) {
        guard let text = try? String(contentsOf: file, encoding: .utf8).lowercased() else { continue }
        read += 1
        let path = String(file.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
        for address in Self.foreign where text.contains(address) {
          if path == Self.reader, address == "opencode.ai" { continue }
          found.append("\(path): \(address)")
        }
      }
    }
    #expect(read > 500, "The sources were read, not an empty folder")
    #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
  }

  /// An old pairing link is still read, and what the app shows or passes on is its own link.
  @Test func anOldPairingLinkIsReadButNeverPassedOn() throws {
    let payload = Data(#"{"code":"Ab3_x-9Q","urls":["https://box.example"]}"#.utf8).base64EncodedString()
    let old = try #require(URL(string: "https://opencode.ai/pair#\(payload)"))
    #expect(OpenCodePairingLink.decode(old.absoluteString)?.origin == "https://box.example")
    #expect(OpenCodePairingLink.shareableURL(for: old)?.scheme == OpenRhoIdentity.urlSchemeAlt)
  }

#if !APP_STORE
  /// The upstream recorder took its upload address from any link a page opened.
  @Test func theRecordersSetupLinksAreNotInstalled() throws {
    let app = try String(contentsOf: resolveRepoRoot().appending(path: "OpenCode/App/OpenCodeApp.swift"), encoding: .utf8)
    #expect(!app.contains("\n      .scrawl("))
  }
#endif
}
