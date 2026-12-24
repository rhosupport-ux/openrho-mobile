import Foundation

/// What an agent is doing, and why it is quiet, in the computer's own words
/// (`openrho.why.*` there). Never a guess: what nobody said is `unknown`.
nonisolated struct AgentState: Equatable, Sendable {
  enum Name: String, Sendable {
    case done, merged, sleeps, works, unknown
    case pullRequestOpen = "pr-open"
    case needsYou = "needs-you"
    case brokeOff = "broke-off"
  }

  enum Reason: String, Sendable {
    case question, permission, timer, limit, agent, credit, error, stopped
    case signIn = "sign-in"
  }

  var name: Name
  var reason: Reason? = nil
  /// When a wait ends.
  var until: Date? = nil

  static let done = AgentState(name: .done)
  static let works = AgentState(name: .works)
  static let needsYou = AgentState(name: .needsYou)

  /// The drawing's name in `shared/state-symbols/state-symbols.json`; what is not known has none.
  var symbol: String? { name == .unknown ? nil : name.rawValue }

  var words: String {
    switch name {
    case .done: "Done"
    case .pullRequestOpen: "Pull request open"
    case .merged: "Merged"
    case .needsYou: reason == .signIn ? "Needs you: sign in" : "Needs you"
    case .works: "Working"
    case .unknown: "Not known"
    case .brokeOff:
      switch reason {
      case .error: "Stopped: an error"
      case .credit: "Stopped: no credit"
      case .limit: "Stopped: plan limit"
      case .stopped: "Stopped: by you"
      default: "Stopped"
      }
    case .sleeps:
      switch reason {
      case .timer: "Waiting for a timer\(untilWords)"
      case .limit: "Waiting for the limit\(untilWords)"
      case .agent: "Waiting for an agent\(untilWords)"
      default: "Waiting"
      }
    }
  }

  private var untilWords: String {
    until.map { " until \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
  }
}

extension AgentState {
  /// An open question or a run this phone sees comes first; then the
  /// computer's own word, which a pull request makes more exact. nil from a
  /// computer that says nothing about any of its chats (`speaks`).
  init?(waitsForYou: Bool, isRunning: Bool, reported: ReportedState?, pushed: PushedSign?, speaks: Bool, now: Date = .now) {
    let said = reported.flatMap { reported in
      Name(rawValue: reported.name).map {
        AgentState(
          name: $0, reason: reported.reason.flatMap(Reason.init(rawValue:)),
          until: reported.until.map { Date(timeIntervalSince1970: $0 / 1000) }
        )
      }
    }
    if waitsForYou { self = .needsYou; return }
    // A run that waits for its limit still counts as running.
    if let said, said.name == .sleeps, said.reason == .limit, let until = said.until, until > now { self = said; return }
    if isRunning { self = .works; return }
    if let said, said.name != .done, said.name != .unknown { self = said; return }
    switch pushed {
    case .live, .merged: self.init(name: .merged)
    case .conflict, .draft, .checksFailed, .needsWork, .checksRunning, .reviewed, .open: self.init(name: .pullRequestOpen)
    case .closed, .pushed, nil:
      guard said != nil || speaks else { return nil }
      self = said ?? AgentState(name: .unknown)
    }
  }
}
