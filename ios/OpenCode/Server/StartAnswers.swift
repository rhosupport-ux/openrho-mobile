import ComposableArchitecture
import Foundation

/// What the person said about themself in the first start or under You, About you.
nonisolated struct StartAnswers: Codable, Equatable, Sendable {
  var job: String?
  /// `builder` (the code and commands) or `results`.
  var view: String?
  /// What they ticked under "Give it hands", by name.
  var hands: [String] = []
  /// Changed under You: it replaces what the computer has.
  var replaces = false
  /// The computers that have heard it.
  var told: Set<String> = []
  /// Went past the first start without a computer: the tabs show at the next launch too.
  var lookedAround = false

  /// `job` as the computer's About you calls it.
  var role: String? {
    switch job {
    case "business": "business_owner"
    case "teacher": "educator"
    case "games": "game_maker"
    default: job
    }
  }
}

extension SharedKey where Self == FileStorageKey<StartAnswers>.Default {
  /// What the person said in the first start or under You, About you.
  static var startAnswers: Self {
    Self[.fileStorage(.documentsDirectory.appending(component: "start-answers.json")), default: StartAnswers()]
  }
}

/// The computer's About you (`GET` and `PUT /api/experimental/rhobear/profile`).
nonisolated struct AboutYou: Decodable, Equatable, Sendable {
  struct Profile: Decodable, Equatable, Sendable {
    struct Apps: Decodable, Equatable, Sendable {
      struct Own: Decodable, Equatable, Sendable { var remember: Bool? }
      var openrho: Own?
    }

    var role: String?
    var view: String?
    var answers: Apps?
    var revision: String

    enum CodingKeys: String, CodingKey {
      case role, answers, revision
      case view = "view_mode"
    }
  }

  var account: String?
  var profile: Profile?

  struct Change: Encodable, Equatable, Sendable {
    struct Fields: Encodable, Equatable, Sendable {
      struct Remember: Encodable, Equatable, Sendable { var remember = true }
      var role: String?
      var view: String?
      var answers: Remember?

      enum CodingKeys: String, CodingKey {
        case role, answers
        case view = "view_mode"
      }
    }

    var account: String?
    var revision: String?
    var fields: Fields

    enum CodingKeys: String, CodingKey { case account, revision, fields }

    /// The computer wants both said, `null` included.
    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(account, forKey: .account)
      try container.encode(revision, forKey: .revision)
      try container.encode(fields, forKey: .fields)
    }
  }

  /// What `answers` adds; nil when there is nothing to add. Without `replaces` an answer already there stays.
  func change(for answers: StartAnswers) -> Change? {
    let role = answers.role.flatMap { new in
      (answers.replaces || profile?.role == nil) && new != profile?.role ? new : nil
    }
    let view = answers.view.flatMap { new in
      (answers.replaces || profile?.view == nil) && new != profile?.view ? new : nil
    }
    guard role != nil || view != nil else { return nil }
    // The phone's page says the AI will know it; a "no" said on the computer stays a no.
    let remember: Change.Fields.Remember? = profile?.answers?.openrho?.remember == nil ? .init() : nil
    return Change(account: account, revision: profile?.revision, fields: .init(role: role, view: view, answers: remember))
  }
}

extension OpenCodeClient {
  /// Tells the computer's AI who it talks to. Asks for what is there first, so nothing written on the computer is lost.
  @concurrent
  static func requestTellAboutYou(_ server: OpenCodeServer, _ answers: StartAnswers) async throws(OpenCodeClientError) {
    let path = "/api/experimental/rhobear/profile"
    let now: AboutYou? = try await request(path: path, server: server)
    guard let change = now?.change(for: answers) else { return }
    _ = try await perform(path: path, method: "PUT", body: try encodedBody(change), server: server)
  }
}
