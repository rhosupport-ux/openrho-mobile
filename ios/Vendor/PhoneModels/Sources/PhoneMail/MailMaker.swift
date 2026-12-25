import Foundation

/// Mail companies whose server is filled in (Android `MailMaker`). Each one was read on its own help
/// page and greeted on 25 December 2026.
public struct MailMaker: Sendable, Equatable {
  public static let port = 993

  public var name: String
  public var host: String
  /// The company's own page about the password an app gets.
  public var help: URL
  /// False where an app can't get in with any password.
  public var takesPassword = true
  /// False where the usual password goes in, once the company's mail settings allow other programs (Yahoo Japan).
  public var appPassword = true
  var domains: [String]
  /// `yahoo.` stands for yahoo.com, yahoo.de and the others.
  var starts: [String] = []

  /// Where the help link goes, in words: shown under the link, so nobody is sent away without knowing where.
  public var helpHost: String { (help.host ?? "").replacingOccurrences(of: "www.", with: "", options: .anchored) }

  public static let all = [
    MailMaker(name: "Gmail", host: "imap.gmail.com", help: URL(string: "https://support.google.com/accounts/answer/185833")!, domains: ["gmail.com", "googlemail.com"]),
    MailMaker(name: "iCloud", host: "imap.mail.me.com", help: URL(string: "https://support.apple.com/en-us/102654")!, domains: ["icloud.com", "me.com", "mac.com"]),
    // Yahoo Japan is another company with its own server: it must come before "yahoo." below.
    MailMaker(name: "Yahoo Japan", host: "imap.mail.yahoo.co.jp", help: URL(string: "https://support.yahoo-net.jp/PccMail/s/")!, appPassword: false, domains: ["yahoo.co.jp"]),
    MailMaker(
      name: "Yahoo", host: "imap.mail.yahoo.com", help: URL(string: "https://help.yahoo.com/kb/SLN15241.html")!,
      domains: ["ymail.com", "rocketmail.com"], starts: ["yahoo."]
    ),
    MailMaker(name: "Fastmail", host: "imap.fastmail.com", help: URL(string: "https://www.fastmail.com/help/articles/360058752854/")!, domains: ["fastmail.com", "fastmail.fm"]),
    MailMaker(name: "Spacemail", host: "mail.spacemail.com", help: URL(string: "https://www.spaceship.com/knowledgebase/")!, domains: ["spacemail.com"]),
    MailMaker(name: "Zoho", host: "imap.zoho.com", help: URL(string: "https://www.zoho.com/mail/help/imap-access.html")!, domains: ["zoho.com", "zohomail.com"]),
    MailMaker(
      name: "GMX", host: "imap.gmx.com", help: URL(string: "https://support.gmx.com/security/2fa/application-specific-passwords.html")!,
      domains: ["gmx.com", "gmx.us"]
    ),
    MailMaker(
      name: "GMX", host: "imap.gmx.net", help: URL(string: "https://support.gmx.com/security/2fa/application-specific-passwords.html")!,
      domains: ["gmx.net", "gmx.de", "gmx.at", "gmx.ch"]
    ),
    // Its server says LOGINDISABLED: only Microsoft's own sign-in gets in.
    MailMaker(
      name: "Outlook.com", host: "outlook.office365.com",
      help: URL(string: "https://support.microsoft.com/en-us/office/modern-authentication-methods-now-needed-to-continue-syncing-outlook-email-in-non-microsoft-email-apps-c5d65390-9676-4763-b41f-d7986499a90d")!,
      takesPassword: false, domains: ["msn.com"], starts: ["outlook.", "hotmail.", "live."]
    ),
  ]

  public static func of(_ address: String) -> MailMaker? {
    let domain = domain(address)
    return all.first { maker in
      maker.domains.contains(domain) || maker.starts.contains { domain.hasPrefix($0) && isLand(domain.dropFirst($0.count)) }
    }
  }

  /// For an address at a person's own domain, whose server they typed.
  public static func at(_ host: String) -> MailMaker? {
    let host = host.trimmingCharacters(in: .whitespaces).lowercased()
    return all.first { $0.host == host }
  }

  public static func isAddress(_ text: String) -> Bool {
    let parts = text.split(separator: "@", omittingEmptySubsequences: false)
    return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".")
      && !text.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }
  }

  private static func domain(_ address: String) -> String {
    guard let at = address.lastIndex(of: "@") else { return "" }
    return address[address.index(after: at)...].trimmingCharacters(in: .whitespaces).lowercased()
  }

  /// `com`, `de` or `co.uk`.
  private static func isLand(_ text: Substring) -> Bool {
    let parts = text.split(separator: ".", omittingEmptySubsequences: false)
    guard let first = parts.first, parts.count <= 2, (2...3).contains(first.count) else { return false }
    return parts.allSatisfy { $0.allSatisfy { ("a"..."z").contains($0) } } && (parts.count == 1 || parts[1].count == 2)
  }
}
