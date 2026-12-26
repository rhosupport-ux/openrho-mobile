import Foundation
import Sharing

/// A machine of the person's own without OpenRho: this iPhone goes to it by ssh, with a key of its own and never a
/// password. Android: OwnMachines.kt.
nonisolated struct OwnMachine: Codable, Equatable, Identifiable, Sendable {
  var name: String
  var host: String
  var port = 22
  var user: String
  /// The fingerprint the person said yes to. Any other one is a hard stop.
  var trusted: String?
  /// Bought with the person's account, by its ID there: it comes and goes with the account.
  var boughtID: String?
  /// What the account knows of a bought one's fingerprints.
  var hostKeys: [String] = []

  /// The account's word goes before the person's: a server set up anew has new keys there.
  var fingerprints: Set<String> { hostKeys.isEmpty ? Set([trusted].compactMap(\.self)) : Set(hostKeys) }

  var address: SshAddress { SshAddress(host: host, port: port, user: user) }

  /// Stands on the page as any computer does. It is saved nowhere else and never spoken to over HTTP.
  var server: OpenCodeServer {
    var server = OpenCodeServer(url: "\(Self.scheme)\(host.contains(":") ? "[\(host)]" : host):\(port)", username: user, password: "")
    server.name = name
    return server
  }

  var id: String { server.persistenceID }

  static let scheme = "ssh://"

  /// `shop`, `shop:2222`, `me@shop` or `[fd7a::1]:2222`; nil when it can't be an address.
  init?(name: String, address: String, user: String) {
    var text = Substring(address.trimmingCharacters(in: .whitespaces))
    if text.hasPrefix(Self.scheme) { text = text.dropFirst(Self.scheme.count) }
    let pattern =
      /(?:([^@\s]+)@)?(?:\[([0-9A-Fa-f:.%a-z]+)\]|([A-Za-z0-9](?:[A-Za-z0-9._\-]*[A-Za-z0-9])?|[0-9A-Fa-f]*:[0-9A-Fa-f:]*:[0-9A-Fa-f:.]*))(?::(\d{1,5}))?/
    guard let match = text.wholeMatch(of: pattern) else { return nil }
    let who = match.1.map(String.init) ?? user.trimmingCharacters(in: .whitespaces)
    guard who.wholeMatch(of: /[A-Za-z0-9._][A-Za-z0-9._\\\-]*/) != nil, let host = match.2 ?? match.3 else { return nil }
    if let port = match.4 {
      guard let number = Int(port), (1...65_535).contains(number) else { return nil }
      self.port = number
    }
    self.host = String(host)
    self.user = who
    let called = name.trimmingCharacters(in: .whitespaces)
    self.name = called.isEmpty ? self.host : called
  }

  /// Nil while it can't be reached by ssh.
  init?(_ server: RhobearServer) {
    guard let host = server.host else { return nil }
    self.init(name: server.name ?? "", address: "\(host.contains(":") ? "[\(host)]" : host):\(server.port ?? 22)", user: server.user ?? "")
    boughtID = server.id
    hostKeys = (server.hostKeys ?? []).filter { $0.hasPrefix("SHA256:") }
  }

  /// The whole line for a shell on the machine: it adds this iPhone's key and leaves the others alone.
  static func lineToPaste(_ key: String) -> String {
    #"mkdir -p ~/.ssh && chmod 700 ~/.ssh && printf '\n%s\n' '\#(key)' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"#
  }
}

nonisolated extension OpenCodeServer {
  var isOwnMachine: Bool { url.hasPrefix(OwnMachine.scheme) }
}

extension SharedKey where Self == FileStorageKey<[OwnMachine]>.Default {
  nonisolated static var ownMachines: Self { Self[.fileStorage(.documentsDirectory.appending(component: "own-machines.json")), default: []] }
}
