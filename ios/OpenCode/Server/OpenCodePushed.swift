import Foundation

/// What agents pushed, as the computer knows it (`GET /api/vcs/pushed`).
nonisolated struct PushedWork: Equatable, Sendable {
  enum Access: String, Sendable {
    case ready
    case noGitHub = "no_gh"
    case signedOut = "signed_out"
    case noRemote = "no_remote"
    case notAsked = "not_asked"
  }

  var access: Access
  /// Newest first.
  var items: [PushedBranch]

  /// The newest item's sign for each chat.
  var signs: [String: PushedSign] {
    Dictionary(items.map { ($0.sessionID, $0.sign) }, uniquingKeysWith: { newest, _ in newest })
  }
}

nonisolated struct PushedBranch: Equatable, Identifiable, Sendable {
  struct Pull: Equatable, Sendable {
    var number: Int
    var title: String
    var state: String
    var url: URL?
    var failed: Int
    var running: Int
    var review: String?
    var conflict = false
  }

  var sessionID: String
  var repo: String
  var branch: String
  var base: String?
  var files: Int
  var additions: Int
  var deletions: Int
  /// GitHub's own page for opening a pull request.
  var page: URL?
  var pull: Pull?
  /// Merged and online by GitHub's own word.
  var isLive: Bool
  var site: URL?
  var at: Double

  var id: String { "\(sessionID)|\(repo)|\(branch)" }
  /// The work went to the main branch itself, so there is nothing to ask for.
  var isStraight: Bool { base == nil || base == branch }
  var title: String { pull.map(\.title)?.nonEmpty ?? (isStraight ? "Pushed straight to \(branch)" : branch) }

  var sign: PushedSign {
    if isLive { return .live }
    guard let pull else { return .pushed }
    return switch pull.state {
    case "merged": .merged
    case "closed": .closed
    case _ where pull.conflict: .conflict
    case "draft": .draft
    case _ where pull.failed > 0: .checksFailed
    case _ where pull.review == "changes_requested": .needsWork
    case _ where pull.running > 0: .checksRunning
    case _ where pull.review == "approved": .reviewed
    case "open": .open
    default: .pushed
    }
  }
}

nonisolated enum PushedSign: String, Equatable, Sendable {
  case live, merged, closed, conflict, draft, checksFailed, needsWork, checksRunning, reviewed, open, pushed

  var title: String {
    switch self {
    case .live: "Live"
    case .merged: "Merged"
    case .closed: "Closed"
    case .draft: "Draft"
    case .conflict: "Conflict"
    case .checksFailed: "Checks Failed"
    case .needsWork: "Needs Work"
    case .checksRunning: "Checks Running"
    case .reviewed: "Reviewed"
    case .open: "Pull Request Open"
    case .pushed: "Pushed"
    }
  }
}

nonisolated extension PushedWork: Decodable {
  private enum CodingKeys: String, CodingKey { case access, items }

  nonisolated init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    access = (try? values.decode(String.self, forKey: .access)).flatMap(Access.init(rawValue:)) ?? .notAsked
    // One item this app can't read never hides the others.
    let read = (try? values.decode([Readable].self, forKey: .items)) ?? []
    items = read.compactMap(\.branch).sorted { $0.at > $1.at }
  }

  private nonisolated struct Readable: Decodable {
    var branch: PushedBranch?
    init(from decoder: any Decoder) throws { branch = try? PushedBranch(from: decoder) }
  }
}

nonisolated extension PushedBranch: Decodable {
  private nonisolated struct Wire: Decodable {
    struct Pull: Decodable {
      struct Checks: Decodable {
        var failed: Int?
        var running: Int?
      }
      var number: Int
      var title: String?
      var state: String?
      var url: String?
      var checks: Checks?
      var review: String?
      var conflict: Bool?
    }
    var sessionID: String
    var repo: String
    var branch: String
    var base: String?
    var at: Double?
    var files: Int?
    var additions: Int?
    var deletions: Int?
    var page: String?
    var pull: Pull?
    var live: String?
  }

  nonisolated init(from decoder: any Decoder) throws {
    let wire = try Wire(from: decoder)
    self.init(
      sessionID: wire.sessionID, repo: wire.repo, branch: wire.branch, base: wire.base,
      files: wire.files ?? 0, additions: wire.additions ?? 0, deletions: wire.deletions ?? 0,
      page: Self.web(wire.page),
      pull: wire.pull.map {
        Pull(
          number: $0.number, title: $0.title ?? "", state: $0.state ?? "", url: Self.web($0.url),
          failed: $0.checks?.failed ?? 0, running: $0.checks?.running ?? 0, review: $0.review,
          conflict: $0.conflict == true
        )
      },
      isLive: wire.live != nil, site: Self.web(wire.live), at: wire.at ?? 0
    )
  }

  /// Only a secure web address is ever opened.
  private static nonisolated func web(_ text: String?) -> URL? {
    guard let text, let url = URL(string: text), url.scheme?.lowercased() == "https", url.host()?.isEmpty == false else { return nil }
    return url
  }
}

nonisolated extension OpenCodeClient {
  /// One chat (GitHub is asked now), or with nil every chat as last seen.
  /// nil from a computer without this list, or one that keeps it from this phone.
  static func requestPushedWork(_ server: OpenCodeServer, sessionID: String?) async throws(OpenCodeClientError) -> PushedWork? {
    do throws(OpenCodeClientError) {
      return try await request(
        path: "/api/vcs/pushed", query: sessionID.map { [URLQueryItem(name: "sessionID", value: $0)] } ?? [], server: server
      ) as PushedWork
    } catch {
      if error.statusCode == 404 || error.statusCode == 403 { return nil }
      throw error
    }
  }
}
